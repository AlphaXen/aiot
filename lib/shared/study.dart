import 'package:flutter/material.dart';

import 'restaurant.dart';
import 'thresholds.dart';

/// 식당 환경 센서 값 (센서룸 테스터 → 서버 /api/state 의 sensors)
class EnvReading {
  const EnvReading({required this.noise, required this.co2, required this.temp, required this.hum});

  /// dB
  final double noise;

  /// ppm
  final double co2;

  /// °C
  final double temp;

  /// %
  final double hum;

  static EnvReading? fromJson(Object? j) {
    if (j is! Map) return null;
    double? d(String k) => (j[k] as num?)?.toDouble();
    final n = d('noise'), c = d('co2'), t = d('temp'), h = d('hum');
    if (n == null || c == null || t == null || h == null) return null;
    return EnvReading(noise: n, co2: c, temp: t, hum: h);
  }

  @override
  bool operator ==(Object other) =>
      other is EnvReading && other.noise == noise && other.co2 == co2 && other.temp == temp && other.hum == hum;

  @override
  int get hashCode => Object.hash(noise, co2, temp, hum);
}

/// 공부하기 좋은 정도 4단계
enum StudyLevel {
  great('매우 쾌적', Color(0xFF16A34A)),
  good('쾌적', Color(0xFF0EA5E9)),
  fair('보통', Color(0xFFCA8A04)),
  poor('비추천', Color(0xFFDC2626)),

  /// 빈 좌석(추정)도 센서 값도 없음 — 점수를 지어내지 않음
  unknown('데이터 없음', Color(0xFF9CA3AF));

  const StudyLevel(this.label, this.color);
  final String label;
  final Color color;
}

/// 항목별 상태 (칩 색)
/// 항목별 상태. unknown = 데이터 없음 (점수에서 빠짐)
enum Grade { good, ok, bad, unknown }

class StudyFactor {
  const StudyFactor(this.label, this.value, this.grade, this.note);
  final String label;
  final String value;
  final Grade grade;

  /// 한 줄 설명 (추천 이유)
  final String note;
}

/// 북카페처럼 조용히 공부하기 좋은지 판단.
///
/// 점수(0~100) = 소음 40% + 빈 좌석 25% + CO₂ 20% + 온도 10% + 습도 5%
/// - 없는 항목(추정 인원 없음 · 센서 없음)은 0점으로 넣지 않고 빼고, 남은 비중을 합 1로 다시 맞춘다 (CLAUDE.md 규칙 3)
/// - 빈 좌석은 서버의 센서 기반 추정 인원으로 계산한다 (테스터 입력 인원이 아님)
/// - 소음: 50 dB 이하 만점 → 80 dB 이상 0점. 55 이하 조용 · 65 이하 보통 · 75 이하 시끄러움 (thresholds.dart)
/// - 빈 좌석: 사용률 30% 이하 만점 → 90% 이상 0점, 정원 초과 0점
/// - CO₂: 800 ppm 이하 만점 → 2000 ppm 이상 0점 (1000 넘으면 졸림 · 집중력 저하)
/// - 온도: 20~24 °C 만점, 벗어난 1 °C마다 25점 감점
/// - 습도: 40~60 % 만점, 벗어난 1 %마다 5점 감점
/// 80점↑ 매우 쾌적 · 65점↑ 쾌적 · 45점↑ 보통 · 그 아래 비추천.
/// 소음 75 dB 초과(붐비는 식당)이거나 빈 좌석이 없으면 점수와 관계없이 비추천.
class StudyComfort {
  StudyComfort._(this.restaurant, this.score, this.level, this.factors, this.hasSensors, this.blocker);

  final Restaurant restaurant;
  final int score;
  final StudyLevel level;
  final List<StudyFactor> factors;

  /// 센서 값이 없으면 빈 좌석만으로 계산
  final bool hasSensors;

  /// 빈 좌석(추정 인원)이 있는지
  bool get hasSeats => restaurant.hasEstimate;

  /// 점수를 낼 수 있는 항목이 하나라도 있는지
  bool get hasData => hasSensors || hasSeats;

  /// 비추천 사유 (소음 · 자리 없음)
  final String? blocker;

  /// 추정 빈 좌석 (없으면 null)
  int? get emptySeats => restaurant.emptySeats;

  /// 가장 좋은 점 · 가장 아쉬운 점 위주로 한 줄 요약
  String get summary {
    if (blocker != null) return blocker!;
    if (!hasData) return '추정 인원도 센서 값도 없어요 (데이터 없음)';
    if (!hasSensors) return '센서 값을 기다리는 중이에요 · 빈 좌석(추정) 기준으로만 계산했어요';
    final bad = factors.where((f) => f.grade == Grade.bad).map((f) => f.note).toList();
    final good = factors.where((f) => f.grade == Grade.good).map((f) => f.note).toList();
    if (bad.isEmpty && good.isNotEmpty) return good.take(2).join(' · ');
    if (bad.isNotEmpty) return bad.take(2).join(' · ');
    return '무난하게 공부할 수 있어요';
  }

  static double _lin(double v, double best, double worst) {
    // best 이하 100, worst 이상 0 (best < worst)
    if (v <= best) return 100;
    if (v >= worst) return 0;
    return 100 * (worst - v) / (worst - best);
  }

  static double _band(double v, double lo, double hi, double perUnit) {
    if (v >= lo && v <= hi) return 100;
    final d = v < lo ? lo - v : v - hi;
    return (100 - d * perUnit).clamp(0, 100).toDouble();
  }

  static StudyComfort of(Restaurant r) {
    final env = r.env;
    final empty = r.emptySeats; // 추정 기준, 없으면 null
    final seatRatio = r.hasEstimate && r.seats > 0 ? r.estCount! / r.seats : null;
    final seatScore = seatRatio == null ? null : (r.overCapacity ? 0.0 : _lin(seatRatio, 0.3, 0.9));

    final factors = <StudyFactor>[
      if (seatRatio == null)
        const StudyFactor('빈 좌석', '데이터 없음', Grade.unknown, '추정 인원이 없어 빈 좌석을 계산하지 않았어요')
      else
        StudyFactor(
          '빈 좌석',
          '약 $empty석',
          seatRatio <= 0.4 ? Grade.good : (seatRatio <= 0.7 ? Grade.ok : Grade.bad),
          seatRatio <= 0.4 ? '빈 자리가 넉넉해요 (약 $empty석)' : (seatRatio <= 0.7 ? '빈 자리 약 $empty석' : '자리가 거의 없어요 (약 $empty석)'),
        ),
    ];

    // 항목 → (점수, 비중). 없는 항목은 넣지 않는다.
    final parts = <String, (double, double)>{
      if (seatScore != null) 'seat': (seatScore, 0.25),
      if (env != null) ...{
        'noise': (_lin(env.noise, kNoiseScoreBestDb, kNoiseScoreWorstDb), 0.40),
        'co2': (_lin(env.co2, 800, 2000), 0.20),
        'temp': (_band(env.temp, 20, 24, 25), 0.10),
        'hum': (_band(env.hum, 40, 60, 5), 0.05),
      },
    };
    final wSum = parts.values.fold(0.0, (a, p) => a + p.$2);
    final score = wSum == 0 ? 0 : (parts.values.fold(0.0, (a, p) => a + p.$1 * p.$2) / wSum).round();

    if (env != null) {
      final tempScore = parts['temp']!.$1, humScore = parts['hum']!.$1;
      factors.addAll([
        StudyFactor(
          '소음',
          '${env.noise.toStringAsFixed(0)} dB',
          env.noise <= kNoiseQuietMaxDb ? Grade.good : (env.noise <= kNoiseNormalMaxDb ? Grade.ok : Grade.bad),
          env.noise <= kNoiseQuietMaxDb
              ? '조용해요'
              : env.noise <= kNoiseNormalMaxDb
              ? '대화 소리가 조금 있어요'
              : !isTooNoisyToStudy(env.noise)
              ? '꽤 시끄러워요 · 이어폰 추천'
              : '너무 시끄러워요',
        ),
        StudyFactor(
          'CO₂',
          '${env.co2.round()} ppm',
          // 800 이하 좋음 · 1000 이하 보통 · 1000 초과(isCo2Anomaly) 나쁨 — 1000 은 보통
          env.co2 <= 800 ? Grade.good : (isCo2Anomaly(env.co2) ? Grade.bad : Grade.ok),
          env.co2 <= 800 ? '공기가 상쾌해요' : (isCo2Anomaly(env.co2) ? '공기가 답답해요 · 졸릴 수 있어요' : '공기 보통'),
        ),
        StudyFactor(
          '온도',
          '${env.temp.toStringAsFixed(1)} °C',
          tempScore >= 100 ? Grade.good : (tempScore >= 50 ? Grade.ok : Grade.bad),
          tempScore >= 100 ? '온도가 딱 좋아요' : (env.temp > 24 ? '조금 더워요' : '조금 추워요'),
        ),
        StudyFactor(
          '습도',
          '${env.hum.toStringAsFixed(0)} %',
          humScore >= 100 ? Grade.good : (humScore >= 50 ? Grade.ok : Grade.bad),
          humScore >= 100 ? '습도 적당해요' : (env.hum > 60 ? '조금 습해요' : '조금 건조해요'),
        ),
      ]);
    }

    String? blocker;
    if (empty == 0) {
      blocker = '빈 좌석이 없어요 (추정)';
    } else if (env != null && isTooNoisyToStudy(env.noise)) {
      blocker = '너무 시끄러워서 공부하기 어려워요 (${env.noise.toStringAsFixed(0)} dB)';
    }
    final level = parts.isEmpty ? StudyLevel.unknown : (blocker != null ? StudyLevel.poor : _levelOf(score));
    return StudyComfort._(r, score, level, factors, env != null, blocker);
  }

  static StudyLevel _levelOf(int score) {
    if (score >= 80) return StudyLevel.great;
    if (score >= 65) return StudyLevel.good;
    if (score >= 45) return StudyLevel.fair;
    return StudyLevel.poor;
  }

  /// 공부하기 좋은 순 (비추천은 뒤로)
  static List<StudyComfort> rank(Iterable<Restaurant> list) {
    final out = list.map(of).toList()
      ..sort((a, b) {
        int rankOf(StudyLevel l) => l == StudyLevel.unknown ? 2 : (l == StudyLevel.poor ? 1 : 0); // 데이터 없음은 맨 뒤
        final pa = rankOf(a.level), pb = rankOf(b.level);
        if (pa != pb) return pa - pb;
        return b.score.compareTo(a.score);
      });
    return out;
  }
}
