import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../shared/aiot_server.dart';
import '../shared/restaurant.dart';
import '../shared/study.dart';
import '../shared/thresholds.dart';

enum LogLevel {
  info('정보'),
  warning('경고'),
  error('오류');

  const LogLevel(this.label);
  final String label;
}

/// 활동 로그 분류 (로그 화면 필터)
enum LogCategory {
  people('입 · 퇴실'),
  admin('관리자 변경'),
  sensor('센서 · 환기'),
  spycam('몰카'),
  ai('AI 추천');

  const LogCategory(this.label);
  final String label;
}

class AdminLog {
  AdminLog(this.level, this.target, this.message, {this.actor = '시스템', this.category = LogCategory.admin, this.id, DateTime? time})
    : time = time ?? DateTime.now();
  final LogLevel level;
  final String target;
  final String message;
  final String actor;
  final LogCategory category;

  /// 서버 이벤트 id
  final int? id;
  final DateTime time;
}

/// 식당마다 센서룸(테스터)에 있는 장치
enum DeviceKind {
  counter('출입 카운터', Icons.sensor_door_outlined),
  env('환경 센서', Icons.thermostat_rounded),
  vent('환기 장치', Icons.air_rounded),
  rf('몰카 탐지 (RF)', Icons.wifi_tethering_rounded);

  const DeviceKind(this.label, this.icon);
  final String label;
  final IconData icon;
}

class Device {
  const Device(this.restaurant, this.kind, {required this.roomId, required this.online, required this.status, this.lastSeen, this.alert = false});
  final Restaurant restaurant;

  /// 서버 room_id (서버에 아직 없으면 식당 id)
  final String roomId;
  final DeviceKind kind;
  final bool online;

  /// 지금 값 · 상태 한 줄
  final String status;
  final DateTime? lastSeen;

  /// 확인이 필요한 상태 (몰카 신호 등)
  final bool alert;

  String get name => '${restaurant.name} ${kind.label}';

  /// 장치 ID (room_id + 장치 종류)
  String get id => '$roomId-${kind.name}';
}

/// 대시보드 '확인 필요' 항목
class AdminAlert {
  const AdminAlert(this.level, this.icon, this.title, this.detail, {this.restaurant});
  final LogLevel level;
  final IconData icon;
  final String title, detail;
  final Restaurant? restaurant;
}

/// 관리자 대시보드 데이터. 모두 센서룸 서버에서 읽습니다.
/// - 식당 혼잡도 · 메뉴 · AI 설정: [RestaurantStore] (사용자 앱과 같은 저장소, [AiotServer]가 3초마다 갱신)
/// - 활동 로그: 서버 이벤트 이력 (/api/events) — 테스터 · 사용자 앱 · 관리자가 한 일
/// - 이용 통계: /api/stats (출입 기록 · 1분 단위 인원 기록 · AI 추천 기록)
class AdminStore extends ChangeNotifier {
  AdminStore._();
  static final instance = AdminStore._();

  static const adminName = '김관리';
  static const adminRole = '학생복지팀';

  /// 테스터가 5초마다 보내는 환경 센서 값이 이 시간 넘게 안 오면 연결 끊김
  static const envTimeout = kStaleAfter; // 기준 한 곳 (thresholds.dart)

  final _srv = AiotServer.instance;
  Timer? _statsTimer;
  bool _started = false;
  bool _loadingLogs = false;
  int _lastLogId = 0;

  final List<AdminLog> logs = [];
  bool logsLoaded = false;

  // ---- 통계 (/api/stats) ----
  bool statsLoaded = false;
  String? statsError;
  List<DateTime> statDays = [];

  /// 최근 7일 식당별 방문자 수 (마지막이 오늘)
  Map<String, List<double>> weeklyVisitors = {};

  /// 최근 7일 AI 추천 요청 수
  List<double> weeklyAiRequests = List.filled(7, 0);

  /// 오늘 식당별 AI 추천 횟수
  Map<String, int> aiToday = {};

  /// 최근 7일 시간대별 평균 이용률 (서버 1분 기록)
  Map<String, Map<int, double>> hourlyLive = {};

  /// 인원 추정 성능 (서버 /api/stats estimate_eval: 같은 1분 표본의 정답 · 추정으로 MAE · NMAE · 기준선)
  Map<String, dynamic>? estimateEval;

  /// 규칙 평가 로그 (서버 /api/rules/log, 상태가 바뀐 때만). 발동하지 않은 규칙도 logs 에 들어 있음
  List<Map<String, dynamic>> ruleLog = const [];

  void start() {
    if (_started) return;
    _started = true;
    _srv.addListener(_onServer);
    loadStats();
    _statsTimer = Timer.periodic(const Duration(seconds: 60), (_) => loadStats());
  }

  void stop() {
    _started = false;
    _srv.removeListener(_onServer);
    _statsTimer?.cancel();
    _statsTimer = null;
    _statsSoon?.cancel();
    _statsSoon = null;
  }

  void _onServer() {
    if (_srv.conn == SpyConn.online && (!logsLoaded || _srv.lastEventId > _lastLogId)) loadLogs();
    notifyListeners();
  }

  // ---- 활동 로그 ----

  Future<void> loadLogs() async {
    if (_loadingLogs) return;
    _loadingLogs = true;
    try {
      final q = logsLoaded ? 'after=$_lastLogId&limit=200' : 'limit=200';
      final j = await _srv.getJson('/api/events?$q');
      final events = (j['events'] as List).cast<Map<String, dynamic>>();
      final fresh = [
        for (final e in events) ?logFromEvent(e),
      ]..sort((a, b) => (b.id ?? 0).compareTo(a.id ?? 0));
      final seen = {for (final l in logs) l.id};
      logs.insertAll(0, fresh.where((l) => !seen.contains(l.id)));
      if (logs.length > 500) logs.removeRange(500, logs.length);
      for (final e in events) {
        _lastLogId = max(_lastLogId, (e['id'] as num).toInt());
      }
      logsLoaded = true;
      // 새 입실 기록이 있으면 '오늘 방문자'도 다시 집계
      if (fresh.any((l) => l.category == LogCategory.people || l.category == LogCategory.ai)) _scheduleStats();
      notifyListeners();
    } catch (e) {
      debugPrint('admin logs failed: $e');
    } finally {
      _loadingLogs = false;
    }
  }

  Timer? _statsSoon;
  void _scheduleStats() {
    _statsSoon ??= Timer(const Duration(seconds: 5), () {
      _statsSoon = null;
      loadStats();
    });
  }

  /// 서버 이벤트 한 건 → 로그 한 줄
  static AdminLog? logFromEvent(Map<String, dynamic> e) {
    final id = (e['id'] as num?)?.toInt();
    final type = e['type'] as String? ?? '';
    final p = (e['payload'] ?? e['data']) is Map ? ((e['payload'] ?? e['data']) as Map).cast<String, dynamic>() : <String, dynamic>{};
    final roomId = e['room_id'] as String? ?? '';
    final time = DateTime.tryParse(e['created_at'] as String? ?? '')?.toLocal();
    final target = roomId == 'all' ? 'AI 추천' : (AiotServer.instance.byId(roomId)?.name ?? roomId);
    final actor = actorOf((e['client_id'] ?? e['clientId']) as String?);
    final n = (p['n'] as num?)?.toInt() ?? 1;

    AdminLog log(LogLevel level, String msg, LogCategory c) =>
        AdminLog(level, target, msg, actor: actor, category: c, id: id, time: time);

    return switch (type) {
      'enter' => log(LogLevel.info, '입실 $n명', LogCategory.people),
      'exit' => log(LogLevel.info, '퇴실 $n명', LogCategory.people),
      'set_count' => log(LogLevel.warning, '인원 수동 보정 ${p['from']}명 → ${p['to']}명', LogCategory.admin),
      'vent_on' => log(LogLevel.info, '환기 장치 켜짐', LogCategory.sensor),
      'vent_off' => log(LogLevel.info, '환기 장치 꺼짐', LogCategory.sensor),
      'sensor_set' => log(
        LogLevel.info,
        p['value'] == null
            ? '${_sensorLabel(p['key'])} 센서 자동으로 복귀'
            : '${_sensorLabel(p['key'])} 센서 값 고정 → ${_sensorValue(p['key'], p['value'])}',
        LogCategory.sensor,
      ),
      'ghost_spawn' => log(
        LogLevel.error,
        '몰카 의심 신호 감지 (${(p['freq'] as num?)?.toStringAsFixed(1) ?? '-'} MHz · ${((p['table'] as num?)?.toInt() ?? 0) + 1}번 테이블 부근)',
        LogCategory.spycam,
      ),
      'camera_removed' => log(LogLevel.info, '몰카 수거 완료', LogCategory.spycam),
      'menu_update' => log(LogLevel.info, '메뉴 변경 · ${p['summary'] ?? '${p['count']}개'}', LogCategory.admin),
      'ai_update' => log(LogLevel.info, '설정 변경 · ${p['summary'] ?? ''}', LogCategory.admin),
      'ai_recommend' => log(LogLevel.info, 'AI 추천 식당으로 안내됨', LogCategory.ai),
      _ => log(LogLevel.info, type, LogCategory.admin),
    };
  }

  static String actorOf(String? clientId) {
    if (clientId == null || clientId.isEmpty) return '시스템';
    if (clientId == AiotServer.instance.clientId) return '나';
    if (clientId.startsWith('admin-')) return '관리자';
    if (clientId.startsWith('app-')) return '사용자 앱';
    return '테스터';
  }

  static const sensorKeys = ['noise', 'co2', 'temp', 'hum'];

  static String _sensorLabel(Object? k) => switch (k) {
    'noise' => '소음',
    'co2' => 'CO₂',
    'temp' => '온도',
    'hum' => '습도',
    _ => '$k',
  };
  static String sensorLabel(String k) => _sensorLabel(k);

  static String _sensorValue(Object? k, Object? v) {
    final x = (v as num?)?.toDouble() ?? 0;
    return switch (k) {
      'noise' => '${x.toStringAsFixed(0)} dB',
      'co2' => '${x.round()} ppm',
      'temp' => '${x.toStringAsFixed(1)} °C',
      'hum' => '${x.toStringAsFixed(0)} %',
      _ => '$x',
    };
  }

  static String sensorValue(String k, double v) => _sensorValue(k, v);

  /// 센서 키별 허용 범위 (서버 rooms.js SENSORS와 같음)
  static const sensorRange = {'noise': (20.0, 110.0), 'co2': (380.0, 5000.0), 'temp': (10.0, 40.0), 'hum': (5.0, 99.0)};

  static double envValue(EnvReading e, String k) => switch (k) {
    'noise' => e.noise,
    'co2' => e.co2,
    'temp' => e.temp,
    _ => e.hum,
  };

  // ---- 통계 ----

  Future<void> loadStats() async {
    try {
      final j = await _srv.getJson('/api/stats');
      List<double> nums(Object? l) => [for (final v in (l as List? ?? const [])) (v as num).toDouble()];
      statDays = [for (final d in (j['days'] as List? ?? const [])) DateTime.parse(d as String)];
      weeklyVisitors = {
        for (final e in ((j['visitors'] as Map?) ?? const {}).entries) _srv.restaurantIdOf(e.key as String): nums(e.value),
      };
      weeklyAiRequests = nums(j['ai_requests']);
      aiToday = {
        for (final e in ((j['ai_today'] as Map?) ?? const {}).entries) _srv.restaurantIdOf(e.key as String): (e.value as num).toInt(),
      };
      hourlyLive = {
        for (final e in ((j['hourly'] as Map?) ?? const {}).entries)
          _srv.restaurantIdOf(e.key as String): {
            for (final h in (e.value as Map).entries) int.parse(h.key as String): (h.value as num).toDouble(),
          },
      };
      estimateEval = (j['estimate_eval'] as Map?)?.cast<String, dynamic>();
      final rl = await _srv.getJson('/api/rules/log?trigger=change&limit=20');
      ruleLog = [for (final e in (rl['entries'] as List? ?? const [])) (e as Map).cast<String, dynamic>()];
      statsLoaded = true;
      statsError = null;
    } catch (e) {
      debugPrint('admin stats failed: $e');
      statsError = '통계를 불러오지 못했어요';
    }
    notifyListeners();
  }

  /// 최근 7일 방문자 (서버 값이 없으면 0)
  List<double> visitorsOf(String restaurantId) => weeklyVisitors[restaurantId] ?? List.filled(7, 0);

  /// 서버에 쌓인 시간대별 이용률(추정 인원 기준). 아직 기록이 없으면 식당 기본 패턴 — 예시(합성) 값이며 화면에 그렇게 표시한다.
  Map<int, double> hourlyOf(Restaurant r) {
    final live = hourlyLive[r.id];
    return live == null || live.isEmpty ? r.hourly : live;
  }

  bool get hasLiveHourly => hourlyLive.values.any((m) => m.isNotEmpty);

  /// 최근 7일 요일 라벨 (마지막은 '오늘')
  List<String> get dayLabels {
    if (statDays.length != 7) return last7DayLabels();
    const dow = ['월', '화', '수', '목', '금', '토', '일'];
    return [for (var i = 0; i < 6; i++) dow[statDays[i].weekday - 1], '오늘'];
  }

  // ---- 장치 상태 (실시간) ----

  bool get serverOnline => _srv.conn == SpyConn.online;

  bool envOnline(Restaurant r) => serverOnline && r.envAt != null && DateTime.now().difference(r.envAt!) < envTimeout;

  /// 마지막 입 · 퇴실 시각 (로그 기준)
  DateTime? lastPeopleAt(Restaurant r) {
    final name = _srv.byRestaurant(r.id)?.name ?? r.name;
    for (final l in logs) {
      if (l.category == LogCategory.people && l.target == name) return l.time;
    }
    return null;
  }

  List<Device> devicesOf(Restaurant r) {
    final room = _srv.byRestaurant(r.id);
    final env = r.env;
    final roomId = room?.id ?? r.id;
    return [
      Device(
        r,
        DeviceKind.counter,
        roomId: roomId,
        online: serverOnline,
        status: '${r.occupiedText} / ${r.seats}명 (추정)',
        lastSeen: lastPeopleAt(r) ?? room?.updatedAt?.toLocal(),
      ),
      Device(
        r,
        DeviceKind.env,
        roomId: roomId,
        online: envOnline(r),
        status: env == null
            ? '값 없음'
            : '${env.noise.toStringAsFixed(0)} dB · ${env.co2.round()} ppm · ${env.temp.toStringAsFixed(1)} °C · ${env.hum.toStringAsFixed(0)} %'
                  '${r.envManual.isEmpty ? '' : ' (고정 ${r.envManual.length})'}',
        lastSeen: r.envAt?.toLocal(),
      ),
      Device(r, DeviceKind.vent, roomId: roomId, online: serverOnline, status: room?.vent == true ? '가동 중' : '꺼짐', lastSeen: room?.updatedAt?.toLocal()),
      Device(
        r,
        DeviceKind.rf,
        roomId: roomId,
        online: serverOnline,
        status: room?.planted == true ? '의심 신호 ${room!.freqMhz?.toStringAsFixed(1) ?? ''} MHz' : '정상',
        alert: room?.planted == true,
        lastSeen: room?.updatedAt?.toLocal(),
      ),
    ];
  }

  List<Device> get devices => [for (final r in RestaurantStore.instance.restaurants) ...devicesOf(r)];
  int get onlineDevices => devices.where((d) => d.online).length;

  /// 지금 확인이 필요한 항목 (알림 배지 · 대시보드)
  List<AdminAlert> get alerts {
    final st = RestaurantStore.instance;
    return [
      if (!serverOnline && _srv.conn == SpyConn.error)
        const AdminAlert(LogLevel.error, Icons.cloud_off_rounded, '센서룸 서버 연결 끊김', '마지막으로 받은 값을 표시하고 있어요'),
      for (final room in _srv.planted)
        AdminAlert(
          LogLevel.error,
          Icons.videocam_off_rounded,
          '${room.name} 몰카 의심 신호',
          '${room.freqMhz?.toStringAsFixed(1) ?? '-'} MHz · 사용자 앱에서 수거하면 해제됩니다',
          restaurant: st.byId(room.restaurantId),
        ),
      for (final r in st.restaurants)
        if (r.congestion == Congestion.veryBusy)
          AdminAlert(LogLevel.warning, Icons.groups_rounded, '${r.name} 매우 혼잡', '추정 혼잡도 ${r.ratioText} · 예상 대기 ${r.waitText}', restaurant: r),
      if (serverOnline)
        for (final r in st.restaurants)
          if (!envOnline(r))
            AdminAlert(
              LogLevel.warning,
              Icons.sensors_off_rounded,
              '${r.name} 환경 센서 신호 없음',
              r.envAt == null ? '테스터가 아직 값을 보내지 않았어요' : '마지막 신호 ${timeAgo(r.envAt!.toLocal())}',
              restaurant: r,
            ),
    ];
  }

  int get alertCount => alerts.length;
}

String timeAgo(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return '방금';
  if (d.inMinutes < 60) return '${d.inMinutes}분 전';
  if (d.inHours < 24) return '${d.inHours}시간 전';
  return '${d.inDays}일 전';
}

String won(int v) => '${v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',')}원';

/// 최근 7일 요일 라벨 (마지막은 '오늘')
List<String> last7DayLabels() {
  final now = DateTime.now();
  const dow = ['월', '화', '수', '목', '금', '토', '일'];
  return [for (var i = 6; i >= 1; i--) dow[now.subtract(Duration(days: i)).weekday - 1], '오늘'];
}
