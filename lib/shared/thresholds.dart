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

/// 소음 (공부 공간 판단). 식당은 손님이 10~30%만 있어도 60~70 dB 라서 도서관 기준(45 dB)이면 모두 시끄럽게 나온다.
/// 일상 기준으로 정함 (운영자 기본값, 2026-12): 이하(<=)는 그 단계에 포함, 초과(>)부터 다음 단계.
///   55 이하 조용(조용한 카페 · 사무실) · 65 이하 보통(일상 대화) · 75 이하 시끄러움(붐비는 카페) · 75 초과 공부 불가(붐비는 식당)
const kNoiseQuietMaxDb = 55.0;
const kNoiseNormalMaxDb = 65.0;
const kNoiseLoudMaxDb = 75.0;

/// 소음 점수: 50 dB 이하 100점 → 80 dB 이상 0점 (직선)
const kNoiseScoreBestDb = 50.0;
const kNoiseScoreWorstDb = 80.0;

/// 공부 불가(비추천) 소음: 초과(>)만. 75 dB 는 아직 "시끄러움", 75.1 dB 부터 비추천
bool isTooNoisyToStudy(double db) => db > kNoiseLoudMaxDb;

/// 센서 · 추정 값이 이 시간보다 오래되면 "마지막 값"으로 표시 (서버 STALE_SEC 와 같음)
const kStaleAfter = Duration(seconds: 30);

/// 예상 대기(분) = (추정 혼잡도 − 0.45) × 40, 0~30분으로 자름. 운영자 기본값(수업 과제 가정).
const kWaitStartRatio = 0.45;
const kWaitMinutesPerRatio = 40.0;
const kWaitMaxMinutes = 30;
