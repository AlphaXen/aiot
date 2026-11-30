import 'package:aiot/shared/restaurant.dart';
import 'package:aiot/shared/thresholds.dart';
import 'package:flutter_test/flutter_test.dart';

/// 서버(/api/state)의 센서 기반 추정 인원(est_count)이 앱 혼잡도 판단에 쓰이는지.
/// 기대값은 실행 전에 고정 (CLAUDE.md 4장).
LiveEstimate est(int? n, {int? low, int? high}) =>
    LiveEstimate(count: n, low: low ?? n, high: high ?? n, reason: 'CO₂ 기여가 가장 큼', used: const ['co2'], at: DateTime(2026, 12, 1, 12), stale: false);

void main() {
  test('혼잡도 경계: 0.4 · 0.6 · 0.8 은 아래 단계에 포함, 바로 위는 다음 단계', () {
    expect(Congestion.fromRatio(0.4), Congestion.relaxed);
    expect(Congestion.fromRatio(24 / 60), Congestion.relaxed); // 학생식당 추정 24명
    expect(Congestion.fromRatio(0.41), Congestion.normal);
    expect(Congestion.fromRatio(0.6), Congestion.normal);
    expect(Congestion.fromRatio(0.61), Congestion.busy);
    expect(Congestion.fromRatio(0.8), Congestion.busy);
    expect(Congestion.fromRatio(0.81), Congestion.veryBusy);
    expect(Congestion.fromRatio(null), Congestion.unknown);
  });

  test('CO₂ 경계: 999 · 1000 정상, 1001 이상 (초과만)', () {
    expect(isCo2Anomaly(999), isFalse);
    expect(isCo2Anomaly(1000), isFalse);
    expect(isCo2Anomaly(1001), isTrue);
  });

  test('추정 인원으로 판단하고 정답(테스터 투입)은 오차 표시에만 (뉴욕버거: 서버 burger → 앱 nyburger)', () {
    final st = RestaurantStore.instance;
    var notified = 0;
    void listener() => notified++;
    st.addListener(listener);
    addTearDown(() => st.removeListener(listener));

    st.applyLive('orange', est: est(10, low: 8, high: 12), trueCount: 30, cap: 80);
    final o = st.byId('orange');
    expect((o.occupied, o.trueCount, o.seats, o.congestion), (10, 30, 80, Congestion.relaxed)); // 추정 10명 기준
    expect(o.estError, -20);
    expect(o.rangeText, '범위 8~12명');

    st.applyLive('orange', est: est(60), trueCount: 60, cap: 80); // 60 / 80 = 0.75
    expect(o.congestion, Congestion.busy);
    expect(notified, 2);

    st.applyLive('orange', est: est(60), trueCount: 60, cap: 80); // 같은 값이면 다시 그리지 않음
    expect(notified, 2);

    st.applyLive('nyburger', est: est(48), trueCount: 48, cap: 40); // 추정 정원 초과
    final b = st.byId('nyburger');
    expect(b.overCapacity, isTrue);
    expect(b.ratio, 1.0);
    expect(b.emptySeats, 0);
    expect(b.congestion, Congestion.veryBusy);

    st.applyLive('faculty', est: est(3)); // cap이 없는 예전 서버 응답이면 좌석 수 유지
    expect(st.byId('faculty').seats, greaterThan(0));
  });

  test('추정이 없으면 "데이터 없음" — 0명으로 채우지 않음', () {
    final st = RestaurantStore.instance;
    st.applyLive('student', est: const LiveEstimate(), trueCount: 18, cap: 60);
    final s = st.byId('student');
    expect(s.occupied, isNull);
    expect(s.hasEstimate, isFalse);
    expect(s.ratio, isNull);
    expect(s.congestion, Congestion.unknown);
    expect(s.occupiedText, '데이터 없음');
    expect(s.waitMinutes, isNull);
    expect(s.emptySeats, isNull);
    expect(s.estError, isNull);
  });

  test('서버 JSON → 추정 (숫자가 아니면 null, 0으로 바꾸지 않음)', () {
    final e = LiveEstimate.fromJson({
      'est_count': 37,
      'est_low': 33,
      'est_high': 41,
      'est_reason': 'CO₂ 기여가 가장 큼 (약 18.5명분 · 50%)',
      'est_used': ['co2', 'noise'],
      'est_excluded': ['temp', 'hum'],
      'est_at': '2026-12-01T03:00:00Z',
      'est_stale': false,
    });
    expect((e.count, e.low, e.high, e.stale), (37, 33, 41, false));
    expect(e.excluded, ['temp', 'hum']);
    final none = LiveEstimate.fromJson({'est_count': null});
    expect(none.count, isNull);
    expect(none.stale, isTrue);
  });

  test('추천: 데이터 없는 식당은 빼고 상위 최대 3곳, 이유 = 최대 기여 항목, 기여 합 = 점수', () {
    final st = RestaurantStore.instance;
    final noon = DateTime(2026, 12, 1, 12); // 네 식당 모두 영업 중인 시각
    st.applyLive('orange', est: est(8), cap: 80); // 0.1
    st.applyLive('student', est: est(54), cap: 60); // 0.9
    st.applyLive('nyburger', est: est(20), cap: 40); // 0.5
    st.applyLive('faculty', est: const LiveEstimate(), cap: 50); // 데이터 없음
    st.updateAiSettings(fixedId: null, weight: 0.6, maxDistance: 800);
    addTearDown(() => st.updateAiSettings(fixedId: 'orange', weight: 0.6, maxDistance: 800));

    const from = RestaurantStore.campusCenter;
    final picks = st.topPicks(from, at: noon);
    expect(picks.length, 3);
    expect(picks.map((p) => p.$1.id), isNot(contains('faculty')));
    expect(picks.first.$1.id, 'orange');
    expect(st.recommend(from, at: noon)!.id, 'orange');

    for (final (_, s) in picks) {
      expect((s.contrib.values.reduce((a, b) => a + b) - s.raw).abs(), lessThan(1e-9));
      expect(s.display, (s.raw * 100).round());
    }
    expect(st.scoreDetail(st.byId('orange'), from, at: noon)!.reason, '여유 기여가 가장 큼');
    expect(st.scoreDetail(st.byId('student'), from, at: noon)!.reason, '가까움 기여가 가장 큼');

    // 가중치가 바뀌면 이유도 바뀐다 (문장 하드코딩이 아님)
    st.updateAiSettings(weight: 0.1);
    expect(st.scoreDetail(st.byId('orange'), from, at: noon)!.reason, '가까움 기여가 가장 큼');
  });

  test('추천: 점수를 낼 수 있는 식당이 하나도 없으면 null (지어내지 않음)', () {
    final st = RestaurantStore.instance;
    for (final r in st.restaurants) {
      st.applyLive(r.id, est: const LiveEstimate());
    }
    st.updateAiSettings(fixedId: null);
    addTearDown(() => st.updateAiSettings(fixedId: 'orange'));
    expect(st.topPicks(RestaurantStore.campusCenter, at: DateTime(2026, 12, 1, 12)), isEmpty);
    expect(st.recommend(RestaurantStore.campusCenter, at: DateTime(2026, 12, 1, 12)), isNull);
    expect(st.totalOccupied, isNull);
  });
}
