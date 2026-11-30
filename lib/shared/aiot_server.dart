import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import 'restaurant.dart';
import 'study.dart';

/// 센서룸 시뮬레이터(D:\html\aiot)와 같은 Railway 서버.
/// 로컬 서버로 테스트: flutter run --dart-define=AIOT_API=http://localhost:3000
const kAiotApi = String.fromEnvironment('AIOT_API', defaultValue: 'https://aiotserver-production.up.railway.app');

/// 서버의 식당(room) 하나. 시뮬레이터에서 '귀신 출몰'을 누르면 [camera]가 채워집니다.
class SpyRoom {
  SpyRoom(this.id, this.name, this.restaurantId);

  /// 서버 room_id (server/src/rooms.js)
  final String id;
  final String name;

  /// 앱의 Restaurant.id (뉴욕버거만 다름: burger ↔ nyburger)
  final String restaurantId;

  /// {table, dx, freq, x} 또는 null
  Map<String, dynamic>? camera;
  DateTime? updatedAt;

  /// 환기 장치 (테스터 · 관리자에서 켜고 끔)
  bool vent = false;

  /// 테스터 · 관리자가 직접 고정한 환경 센서 값 {noise, co2, temp, hum}
  Map<String, double> sensorOverride = const {};

  bool get planted => camera != null;
  double? get freqMhz => (camera?['freq'] as num?)?.toDouble();
}

enum SpyConn { connecting, online, error }

enum RemoveResult { caught, alreadyGone, failed }

/// 센서룸 서버(/api/state)를 3초마다 읽어 사용자 앱 · 관리자 대시보드에 반영합니다.
/// - 식당 혼잡도 · 위치: 테스터에서 ＋/− 한 인원(count), 수용 인원(cap), 좌표(lat · lng) → [RestaurantStore.applyLive]
/// - 관리자 설정: 메뉴 · AI 추천 설정(config) → [RestaurantStore.applyConfig]
/// - 몰카 탐지: 설치된 몰카(camera). 앱에서 찾은 몰카는 '수거'로 보고하고,
///   서버가 SSE로 camera_removed 를 뿌리면 시뮬레이터 화면에서 귀신이 잡히는 애니메이션이 재생됩니다.
/// 관리자 대시보드의 변경(인원 보정 · 메뉴 · AI 설정 · 환기 · 센서 고정)도 이 클래스로 서버에 저장합니다.
class AiotServer extends ChangeNotifier {
  AiotServer._();
  static final instance = AiotServer._();

  final rooms = [
    SpyRoom('student', '학생식당', 'student'),
    SpyRoom('orange', '오렌지식당', 'orange'),
    SpyRoom('faculty', '교수식당', 'faculty'),
    SpyRoom('burger', '뉴욕버거', 'nyburger'),
  ];

  SpyConn conn = SpyConn.connecting;
  DateTime? syncedAt;

  /// 서버 이벤트 id 중 가장 큰 값 (관리자 활동 로그가 새 이벤트를 받을 때 사용)
  int lastEventId = 0;

  static final _rand = Random().nextInt(0x7fffffff).toRadixString(16);

  /// 이벤트 이력에 남는 보낸 쪽 (app- 사용자 앱 · admin- 관리자 대시보드)
  String clientId = 'app-$_rand';

  final _http = http.Client();
  Timer? _timer;
  bool _fetching = false;

  // 저장 요청 중이거나 그 사이에 시작된 새로고침 결과는 버림 (방금 바꾼 값이 옛 값으로 깜박이지 않게)
  int _writing = 0;
  int _writeGen = 0;

  List<SpyRoom> get planted => rooms.where((r) => r.planted).toList();

  SpyRoom? byId(String id) {
    for (final r in rooms) {
      if (r.id == id) return r;
    }
    return null;
  }

  SpyRoom? byRestaurant(String restaurantId) {
    for (final r in rooms) {
      if (r.restaurantId == restaurantId) return r;
    }
    return null;
  }

  String serverIdOf(String restaurantId) => byRestaurant(restaurantId)?.id ?? restaurantId;
  String restaurantIdOf(String serverId) => byId(serverId)?.restaurantId ?? serverId;

  /// [role]: 'app'(사용자 앱) · 'admin'(관리자 대시보드)
  void start({String role = 'app'}) {
    clientId = '$role-$_rand';
    if (_timer != null) return;
    refresh();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => refresh());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> refresh() async {
    if (_fetching) return;
    _fetching = true;
    final gen = _writeGen;
    try {
      final j = await getJson('/api/state');
      if (_writing == 0 && gen == _writeGen) {
        for (final s in (j['rooms'] as List).cast<Map<String, dynamic>>()) {
          _apply(s);
        }
        _applyConfig(j['config']);
      }
      lastEventId = max(lastEventId, (j['last_event_id'] as num?)?.toInt() ?? 0);
      conn = SpyConn.online;
      syncedAt = DateTime.now();
      RestaurantStore.instance.markSynced(syncedAt!);
    } catch (e) {
      debugPrint('aiot server refresh failed: $e');
      conn = SpyConn.error;
      RestaurantStore.instance.setAllSensorsOnline(false); // 마지막 값 유지
    } finally {
      _fetching = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> getJson(String path) async {
    final res = await _http.get(Uri.parse('$kAiotApi$path')).timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
    return jsonDecode(res.body) as Map<String, dynamic>;
  }

  void _apply(Map<String, dynamic>? s) {
    if (s == null) return;
    final r = byId(s['room_id'] as String? ?? '');
    if (r == null) return;
    r.camera = (s['camera'] as Map?)?.cast<String, dynamic>();
    r.updatedAt = DateTime.tryParse(s['updated_at'] as String? ?? '');
    r.vent = s['vent'] == true;
    r.sensorOverride = {
      for (final e in ((s['sensor_override'] as Map?) ?? const {}).entries)
        if (e.value is num) e.key as String: (e.value as num).toDouble(),
    };
    // count = 테스터가 넣은 인원(시뮬레이션 정답) · est_count = 서버가 센서로 추정한 인원 (앱 판단은 추정값)
    final count = s['count'];
    if (count is num || s.containsKey('est_count')) {
      final lat = s['lat'], lng = s['lng'];
      RestaurantStore.instance.applyLive(
        r.restaurantId,
        est: LiveEstimate.fromJson(s),
        trueCount: count is num ? count.toInt() : null,
        cap: (s['cap'] as num?)?.toInt(),
        position: lat is num && lng is num ? LatLng(lat.toDouble(), lng.toDouble()) : null,
      );
      RestaurantStore.instance.applyEnv(
        r.restaurantId,
        EnvReading.fromJson(s['sensors']),
        DateTime.tryParse(s['sensors_at'] as String? ?? ''),
        r.sensorOverride.keys.toSet(),
      );
    }
  }

  /// 서버 config {menus: {room_id: [...]}, ai: {...}} → 앱 식당 id 기준으로 바꿔 반영
  void _applyConfig(Object? config) {
    if (config is! Map) return;
    final menus = config['menus'];
    final ai = config['ai'];
    RestaurantStore.instance.applyConfig(
      menus: menus is Map
          ? {
              for (final e in menus.entries)
                if (e.value is List) restaurantIdOf(e.key as String): [for (final m in e.value as List) MenuItem.fromJson(m)],
            }
          : null,
      ai: ai is Map
          ? AiSettings(
              fixedRecommendId: ai['fixedRecommendId'] is String ? restaurantIdOf(ai['fixedRecommendId'] as String) : null,
              congestionWeight: (ai['congestionWeight'] as num?)?.toDouble() ?? 0.6,
              maxDistanceMeters: (ai['maxDistanceMeters'] as num?)?.toDouble() ?? 800,
            )
          : null,
    );
  }

  /// 서버에 저장. 성공하면 null, 실패하면 화면에 보여 줄 사유.
  Future<String?> _send(String method, String path, Map<String, Object?> body) async {
    _writing++;
    _writeGen++;
    try {
      final req = http.Request(method, Uri.parse('$kAiotApi$path'))
        ..headers['Content-Type'] = 'application/json'
        ..body = jsonEncode({...body, 'clientId': clientId});
      final res = await http.Response.fromStream(await _http.send(req)).timeout(const Duration(seconds: 8));
      final j = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body) as Map<String, dynamic>;
      _apply((j['state'] as Map?)?.cast<String, dynamic>());
      if (j['config'] != null) _applyConfig(j['config']);
      final id = (j['id'] as num?)?.toInt();
      if (id != null) lastEventId = max(lastEventId, id);
      if (res.statusCode == 200) return null;
      return switch (j['error']) {
        'room is full' => '정원이 가득 찼어요',
        'room is empty' => '이미 인원이 0명이에요',
        'value out of range' => '허용 범위를 벗어난 값이에요',
        final Object e => '서버가 거절했어요 ($e)',
        _ => '서버 오류 (HTTP ${res.statusCode})',
      };
    } catch (e) {
      debugPrint('$method $path failed: $e');
      return '서버에 연결하지 못했어요';
    } finally {
      _writing--;
      notifyListeners();
    }
  }

  Future<String?> _action(String restaurantId, String type, [Map<String, Object?> extra = const {}]) =>
      _send('POST', '/api/rooms/${serverIdOf(restaurantId)}/actions', {'type': type, ...extra});

  /// 관리자: 인원 수동 보정 → 테스터 화면 인원도 바뀜
  Future<String?> setCount(String restaurantId, int value) => _action(restaurantId, 'set_count', {'value': value});

  /// 관리자: 환기 장치 켜기 · 끄기 → 테스터 환기 애니메이션
  Future<String?> setVent(String restaurantId, bool on) => _action(restaurantId, on ? 'vent_on' : 'vent_off');

  /// 관리자: 환경 센서 값 고정 (value = null 이면 자동으로 되돌림) → 테스터 슬라이더 · 사용자 앱 공부 공간
  Future<String?> setSensor(String restaurantId, String key, double? value) =>
      _action(restaurantId, 'sensor_set', {'key': key, 'value': value});

  /// 관리자: 식당 메뉴 전체 저장 → 사용자 앱 식당 상세 '오늘의 메뉴'
  Future<String?> saveMenus(String restaurantId, List<MenuItem> menus, String summary) => _send(
    'PUT',
    '/api/admin/menus/${serverIdOf(restaurantId)}',
    {'menus': [for (final m in menus) m.toJson()], 'summary': summary},
  );

  /// 관리자: AI 추천 설정 저장 → 사용자 앱 '내 위치로 추천받기'
  Future<String?> saveAi(AiSettings s, String summary) => _send('PUT', '/api/admin/ai', {
    'fixedRecommendId': s.fixedRecommendId == null ? null : serverIdOf(s.fixedRecommendId!),
    'congestionWeight': s.congestionWeight,
    'maxDistanceMeters': s.maxDistanceMeters,
    'summary': summary,
  });

  /// 사용자 앱: AI 추천을 받았다고 기록 (관리자 'AI 추천 현황' · 통계)
  Future<void> reportRecommendation(String restaurantId) async {
    try {
      await _http
          .post(
            Uri.parse('$kAiotApi/api/recommendations'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'room': serverIdOf(restaurantId), 'clientId': clientId}),
          )
          .timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('recommendation report failed: $e');
    }
  }

  /// 카메라로 찾은 몰카를 수거 → 시뮬레이터에서 귀신 검거
  Future<RemoveResult> removeCamera(SpyRoom room) async {
    try {
      final res = await _http
          .post(
            Uri.parse('$kAiotApi/api/rooms/${room.id}/actions'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'type': 'camera_removed', 'clientId': clientId}),
          )
          .timeout(const Duration(seconds: 8));
      final j = res.body.isEmpty ? <String, dynamic>{} : jsonDecode(res.body) as Map<String, dynamic>;
      _apply((j['state'] as Map?)?.cast<String, dynamic>());
      notifyListeners();
      if (res.statusCode == 200) return RemoveResult.caught;
      if (res.statusCode == 409) return RemoveResult.alreadyGone;
      return RemoveResult.failed;
    } catch (e) {
      debugPrint('camera_removed failed: $e');
      return RemoveResult.failed;
    }
  }
}
