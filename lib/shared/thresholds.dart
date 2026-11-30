/// 판정 기준 — 앱 전체에서 이 파일 한 곳만 쓴다 (CLAUDE.md 규칙 1).
/// 서버(센서룸 server/src/config.js)와 같은 값이어야 한다. 다르면 테스트(test/thresholds_test.dart)가 실패하도록 고정값을 둔다.
library;

/// 혼잡도 단계 경계: 경계값 "이하(<=)"는 아래 단계에 포함.
///   ratio <= 0.4 여유 · <= 0.6 보통 · <= 0.8 혼잡 · 그 위 매우 혼잡
const kCongestionRelaxedMax = 0.4;
const kCongestionNormalMax = 0.6;
const kCongestionBusyMax = 0.8;

/// CO₂ 이상 판정: 초과(>)만 이상. 1000 은 정상, 1001 은 이상. 수업용 비교 기준(법규 · 건강 판정 아님).
const kCo2ThresholdPpm = 1000.0;
bool isCo2Anomaly(double co2) => co2 > kCo2ThresholdPpm;

/// 센서 · 추정 값이 이 시간보다 오래되면 "마지막 값"으로 표시 (서버 STALE_SEC 와 같음)
const kStaleAfter = Duration(seconds: 30);

/// 예상 대기(분) = (추정 혼잡도 − 0.45) × 40, 0~30분으로 자름. 운영자 기본값(수업 과제 가정).
const kWaitStartRatio = 0.45;
const kWaitMinutesPerRatio = 40.0;
const kWaitMaxMinutes = 30;
