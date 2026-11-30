import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:aiot/admin/admin_app.dart';
import 'package:aiot/shared/restaurant.dart';
import 'package:aiot/mobile/mobile_app.dart';
import 'package:aiot/mobile/screens/restaurant_detail_screen.dart';

void main() {
  testWidgets('사용자 앱: 홈에 AI 추천과 4개 식당 혼잡도 표시', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MobileApp());
    expect(find.text('내 위치로 추천받기'), findsOneWidget);
    for (final name in ['학생식당', '오렌지식당', '뉴욕버거', '교수식당']) {
      expect(find.text(name), findsWidgets, reason: name);
    }
  });

  testWidgets('사용자 앱: 지도 탭이 화면 전체를 채움 (위쪽 띠로 줄어들던 버그)', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MobileApp());
    await tester.tap(find.text('지도'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getSize(find.byType(FlutterMap)).height, greaterThan(700));
  });

  testWidgets('사용자 앱: 몰카 탐지 탭', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MobileApp());
    expect(find.text('몰래카메라 감시 중 · 모두 안전'), findsOneWidget); // 홈 배너
    await tester.tap(find.text('몰카 탐지'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('몰래카메라 찾기'), findsOneWidget);
    expect(find.text('식당별 RF 감시'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('혼잡도 단계와 AI 추천(개발 단계: 오렌지식당 고정)', () {
    expect(Congestion.fromRatio(0.3), Congestion.relaxed);
    expect(Congestion.fromRatio(0.5), Congestion.normal);
    expect(Congestion.fromRatio(0.7), Congestion.busy);
    expect(Congestion.fromRatio(0.9), Congestion.veryBusy);
    final store = RestaurantStore.instance;
    expect(store.recommend(RestaurantStore.campusCenter)!.name, '오렌지식당');
    // 서버에 연결되기 전에는 추정 인원이 없으므로 데이터 없음 (예전처럼 가짜 초기 인원을 보여 주지 않음)
    expect(store.byId('orange').congestion, Congestion.unknown);
    expect(store.byId('student').congestion, Congestion.unknown);
  });

  testWidgets('사용자 앱: 식당 상세 페이지', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(home: RestaurantDetailScreen(restaurant: RestaurantStore.instance.byId('orange'))));
    expect(find.text('실시간 혼잡도'), findsOneWidget);
    expect(find.text('시간대별 혼잡도'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('관리자 대시보드: 개요와 모든 페이지', (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const AdminApp());
    expect(find.text('식당별 실시간 혼잡도'), findsOneWidget);
    expect(tester.takeException(), isNull);

    for (final label in ['식당 · 혼잡도', '메뉴 관리', 'IoT 센서', 'AI 추천 설정', '이용 통계', '활동 로그', '대시보드']) {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: label);
    }
  });

  test('관리자가 서버에 저장한 메뉴 · AI 설정이 사용자 앱 데이터에 반영', () {
    final st = RestaurantStore.instance;
    final before = st.byId('student').menus;
    final menus = [MenuItem('김치찌개', 5000, tag: '신메뉴'), MenuItem('라면', 3000, soldOut: true)];
    st.applyConfig(
      menus: {'nyburger': menus},
      ai: const AiSettings(fixedRecommendId: 'faculty', congestionWeight: 0.3, maxDistanceMeters: 1200),
    );
    expect(st.byId('nyburger').menus, menus);
    expect(st.byId('nyburger').menus.last.soldOut, isTrue);
    expect(st.byId('student').menus, before, reason: '서버에 없는 식당은 기본 메뉴 유지');
    expect(st.recommend(RestaurantStore.campusCenter)!.id, 'faculty');
    expect((st.congestionWeight, st.maxDistanceMeters), (0.3, 1200));

    // 메뉴 JSON 왕복
    expect(MenuItem.fromJson(menus.first.toJson()), menus.first);

    st.applyConfig(ai: const AiSettings(fixedRecommendId: 'orange'));
  });

  test('AI 추천: 고정 해제 시 점수 기반 선택', () {
    final st = RestaurantStore.instance;
    expect(st.fixedRecommendId, 'orange');
    st.updateAiSettings(fixedId: null);
    final noon = DateTime(2026, 12, 1, 12);
    st.applyLive('orange', est: const LiveEstimate(count: 30, stale: false), cap: 80);
    final picks = st.topPicks(RestaurantStore.campusCenter, at: noon);
    expect(st.recommend(RestaurantStore.campusCenter, at: noon), picks.first.$1);
    st.updateAiSettings(fixedId: 'orange');
    expect(st.recommend(RestaurantStore.campusCenter)!.id, 'orange');
  });
}
