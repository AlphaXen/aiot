import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';

import 'aiot_server.dart';
import 'study.dart';

/// 혼잡도 4단계 (원형 아이콘 테두리 색으로 표시). 센서룸 테스터와 같은 단계 · 같은 기준.
enum Congestion {
  relaxed('여유', Color(0xFF22C55E), Color(0xFF16A34A)),
  normal('보통', Color(0xFFFACC15), Color(0xFFCA8A04)),
  busy('혼잡', Color(0xFFF97316), Color(0xFFEA580C)),
  veryBusy('매우 혼잡', Color(0xFFEF4444), Color(0xFFDC2626));

  const Congestion(this.label, this.color, this.textColor);
  final String label;

  /// 테두리·막대 등 면 색
  final Color color;

  /// 흰 배경 위 글자용(노랑은 가독성이 낮아 한 톤 진하게)
  final Color textColor;

  /// 40%까지 여유 · 60%까지 보통 · 80%까지 혼잡 · 그 이상 매우 혼잡
  static Congestion fromRatio(double r) {
    if (r <= 0.4) return Congestion.relaxed;
    if (r <= 0.6) return Congestion.normal;
    if (r <= 0.8) return Congestion.busy;
    return Congestion.veryBusy;
  }
}

class MenuItem {
  MenuItem(this.name, this.price, {this.tag, this.soldOut = false});
  final String name;
  final int price;
  final String? tag;

  /// 품절 여부 (관리자 화면에서 변경)
  final bool soldOut;

  MenuItem copyWith({String? name, int? price, Object? tag = _keep, bool? soldOut}) => MenuItem(
    name ?? this.name,
    price ?? this.price,
    tag: tag == _keep ? this.tag : tag as String?,
    soldOut: soldOut ?? this.soldOut,
  );

  Map<String, Object?> toJson() => {'name': name, 'price': price, 'tag': tag, 'soldOut': soldOut};

  static MenuItem fromJson(Object? j) {
    final m = j is Map ? j : const {};
    return MenuItem(
      m['name'] as String? ?? '',
      (m['price'] as num?)?.toInt() ?? 0,
      tag: m['tag'] as String?,
      soldOut: m['soldOut'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MenuItem && other.name == name && other.price == price && other.tag == tag && other.soldOut == soldOut;

  @override
  int get hashCode => Object.hash(name, price, tag, soldOut);
}

/// 관리자 'AI 추천 설정' (서버 config.ai)
class AiSettings {
  const AiSettings({this.fixedRecommendId, this.congestionWeight = 0.6, this.maxDistanceMeters = 800});

  /// 개발 단계: 추천 결과를 이 식당으로 고정 (null 이면 점수 계산 사용)
  final String? fixedRecommendId;

  /// 점수 계산에서 혼잡도 비중 (0~1, 나머지는 거리)
  final double congestionWeight;

  /// 이 거리(m) 이상은 거리 점수 최하
  final double maxDistanceMeters;

  @override
  bool operator ==(Object other) =>
      other is AiSettings &&
      other.fixedRecommendId == fixedRecommendId &&
      other.congestionWeight == congestionWeight &&
      other.maxDistanceMeters == maxDistanceMeters;

  @override
  int get hashCode => Object.hash(fixedRecommendId, congestionWeight, maxDistanceMeters);
}

class Restaurant {
  Restaurant({
    required this.id,
    required this.name,
    required this.category,
    required this.icon,
    required this.place,
    required this.position,
    required this.openHours,
    required this.openHour,
    required this.closeHour,
    required this.seats,
    required this.occupied,
    required this.menus,
    required this.hourly,
    this.payments = const ['카드', '학생증'],
  });

  final String id;
  final String name;
  final String category;
  final IconData icon;

  /// 건물·층 등 교내 위치 설명
  final String place;

  /// 식당 위치. 서버(센서룸 rooms.js의 lat · lng)로 덮어씁니다.
  LatLng position;
  final String openHours;
  final int openHour;
  final int closeHour;
  /// 수용 인원. 서버(센서룸 테스터)의 cap으로 덮어씁니다.
  int seats;

  /// 현재 인원. 테스터에서 정원보다 10명까지 더 들어올 수 있어 seats를 넘을 수 있습니다.
  int occupied;
  /// 오늘의 메뉴. 관리자가 한 번이라도 저장하면 서버(config.menus) 값으로 덮어씁니다.
  List<MenuItem> menus;

  /// 시간대별 평균 혼잡률 (key: 시, value: 0~1)
  final Map<int, double> hourly;
  final List<String> payments;
  bool favorite = false;

  /// 혼잡도 센서 연결 상태 (끊기면 마지막 값 유지)
  bool sensorOnline = true;

  /// 환경 센서 (소음 · CO₂ · 온도 · 습도). 센서룸 테스터가 서버로 5초마다 보냄. 없으면 null.
  EnvReading? env;
  DateTime? envAt;

  /// 테스터에서 직접 고정한 센서 키 (noise · co2 · temp · hum)
  Set<String> envManual = const {};

  double get ratio => seats <= 0 ? 0 : (occupied / seats).clamp(0.0, 1.0);

  /// 정원 초과 (테스터의 '정원 초과' 배지와 같은 조건)
  bool get overCapacity => occupied > seats;
  Congestion get congestion => Congestion.fromRatio(ratio);

  /// 좌석 점유율로 추정한 대기 시간(분)
  int get waitMinutes => ((ratio - 0.45) * 40).clamp(0, 30).round();

  bool isOpenAt(DateTime t) => t.hour >= openHour && t.hour < closeHour;
}

/// 식당 혼잡도 저장소.
/// 아래 목록은 서버에 연결되기 전의 초기값이고, 연결되면 [AiotServer]가 3초마다
/// 센서룸 서버의 인원 · 수용 인원으로 [applyLive] 합니다 (테스터에서 ＋/− 하면 바로 반영).
class RestaurantStore extends ChangeNotifier {
  RestaurantStore._();
  static final instance = RestaurantStore._();

  /// 식당 4곳의 가운데. GPS를 못 쓸 때 기본 위치로도 사용합니다.
  static const campusCenter = LatLng(36.79888, 127.074947);

  DateTime updatedAt = DateTime.now();

  final List<Restaurant> restaurants = [
    Restaurant(
      id: 'student',
      name: '학생식당',
      category: '한식 · 백반',
      icon: Icons.rice_bowl_rounded,
      place: '학생회관 1층',
      position: const LatLng(36.797520, 127.077506),
      openHours: '11:00 - 19:00',
      openHour: 11,
      closeHour: 19,
      seats: 60,
      occupied: 54,
      menus: [
        MenuItem('제육볶음 정식', 5500, tag: '인기'),
        MenuItem('된장찌개 백반', 5000),
        MenuItem('돈까스 카레', 5500),
        MenuItem('비빔밥', 4500, tag: '가성비'),
      ],
      hourly: const {11: .45, 12: .95, 13: .85, 14: .4, 15: .2, 16: .2, 17: .55, 18: .8},
    ),
    Restaurant(
      id: 'orange',
      name: '오렌지식당',
      category: '분식 · 덮밥',
      icon: Icons.ramen_dining_rounded,
      place: '공학관 지하 1층',
      position: const LatLng(36.798259, 127.072388),
      openHours: '10:30 - 20:00',
      openHour: 10,
      closeHour: 20,
      seats: 80,
      occupied: 22,
      menus: [
        MenuItem('치즈 김치볶음밥', 5500, tag: '인기'),
        MenuItem('참치마요 덮밥', 5000),
        MenuItem('라볶이', 4500),
        MenuItem('김밥 + 우동 세트', 6000, tag: '세트'),
      ],
      hourly: const {10: .15, 11: .3, 12: .65, 13: .5, 14: .25, 15: .15, 16: .2, 17: .35, 18: .5, 19: .3},
    ),
    Restaurant(
      id: 'nyburger',
      name: '뉴욕버거',
      category: '버거 · 양식',
      icon: Icons.lunch_dining_rounded,
      place: '중앙도서관 옆',
      position: const LatLng(36.800239, 127.074679),
      openHours: '10:00 - 21:00',
      openHour: 10,
      closeHour: 21,
      seats: 40,
      occupied: 27,
      menus: [
        MenuItem('클래식 치즈버거 세트', 7900, tag: '인기'),
        MenuItem('더블 베이컨 버거', 8900),
        MenuItem('치킨 텐더 세트', 7500),
        MenuItem('감자튀김', 2500),
      ],
      hourly: const {10: .1, 11: .35, 12: .8, 13: .75, 14: .45, 15: .3, 16: .35, 17: .5, 18: .7, 19: .5, 20: .3},
    ),
    Restaurant(
      id: 'faculty',
      name: '교수식당',
      category: '정식 · 일품',
      icon: Icons.restaurant_rounded,
      place: '본관 2층',
      position: const LatLng(36.800239, 127.074679),
      openHours: '11:30 - 14:00',
      openHour: 11,
      closeHour: 14,
      seats: 50,
      occupied: 44,
      menus: [
        MenuItem('오늘의 정식', 7000, tag: '추천'),
        MenuItem('한우 국밥', 8000),
        MenuItem('연어 포케', 8500),
      ],
      hourly: const {11: .5, 12: .9, 13: .7},
      payments: const ['카드', '교직원증'],
    ),
  ];

  Restaurant byId(String id) => restaurants.firstWhere((r) => r.id == id);

  int get totalOccupied => restaurants.fold(0, (a, r) => a + r.occupied);
  int get totalSeats => restaurants.fold(0, (a, r) => a + r.seats);

  /// 혼잡도 새로고침: 센서룸 서버에서 지금 인원을 다시 읽습니다.
  Future<void> refresh() => AiotServer.instance.refresh();

  /// 서버에서 받은 실시간 인원 반영 (AiotServer가 호출)
  void applyLive(String id, int count, {int? cap, LatLng? position}) {
    final i = restaurants.indexWhere((r) => r.id == id);
    if (i < 0) return;
    final r = restaurants[i];
    final seats = cap != null && cap > 0 ? cap : r.seats;
    final pos = position ?? r.position;
    if (r.occupied == count && r.seats == seats && r.position == pos && r.sensorOnline) return;
    r
      ..occupied = count < 0 ? 0 : count
      ..seats = seats
      ..position = pos
      ..sensorOnline = true;
    notifyListeners();
  }

  /// 서버에서 받은 환경 센서 값 반영 (AiotServer가 호출)
  void applyEnv(String id, EnvReading? env, DateTime? at, Set<String> manual) {
    final i = restaurants.indexWhere((r) => r.id == id);
    if (i < 0) return;
    final r = restaurants[i];
    if (r.env == env && r.envAt == at && setEquals(r.envManual, manual)) return;
    r
      ..env = env
      ..envAt = at
      ..envManual = manual;
    notifyListeners();
  }

  /// 같은 좌표(같은 건물)에 있는 식당끼리 묶음. 지도에서 마커를 하나로 합칠 때 사용.
  static List<List<Restaurant>> groupByPosition(Iterable<Restaurant> list) {
    final groups = <String, List<Restaurant>>{};
    for (final r in list) {
      // 소수 5자리 ≈ 1m
      final key = '${r.position.latitude.toStringAsFixed(5)},${r.position.longitude.toStringAsFixed(5)}';
      groups.putIfAbsent(key, () => []).add(r);
    }
    return groups.values.toList();
  }

  void markSynced(DateTime t) {
    updatedAt = t;
    notifyListeners();
  }

  void setAllSensorsOnline(bool online) {
    if (restaurants.every((r) => r.sensorOnline == online)) return;
    for (final r in restaurants) {
      r.sensorOnline = online;
    }
    notifyListeners();
  }

  void toggleFavorite(Restaurant r) {
    r.favorite = !r.favorite;
    notifyListeners();
  }

  // ---- 관리자 기능 ----

  /// 서버 config(관리자 설정) 반영 (AiotServer가 호출). [menus]는 앱 식당 id 기준, 없는 식당은 기본 메뉴 유지.
  void applyConfig({Map<String, List<MenuItem>>? menus, AiSettings? ai}) {
    var changed = false;
    if (menus != null) {
      for (final e in menus.entries) {
        final i = restaurants.indexWhere((r) => r.id == e.key);
        if (i < 0 || listEquals(restaurants[i].menus, e.value)) continue;
        restaurants[i].menus = e.value;
        changed = true;
      }
    }
    if (ai != null && ai != aiSettings && !holdAi) {
      aiSettings = ai;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  // ---- 관리자 기능 (서버에 저장 → 사용자 앱 · 테스터에 반영) ----
  // 화면에는 바로 반영하고, 서버가 거절하면 서버 값으로 되돌립니다. 실패 사유를 돌려주고 성공하면 null.

  /// 좌석 사용 수 수동 보정 (테스터와 같이 정원 + 10명까지)
  Future<String?> setOccupied(Restaurant r, int occupied) async {
    r.occupied = occupied.clamp(0, r.seats + 10);
    updatedAt = DateTime.now();
    notifyListeners();
    final err = await AiotServer.instance.setCount(r.id, r.occupied);
    if (err != null) unawaited(refresh());
    return err;
  }

  /// 식당 메뉴 전체 저장. [summary]는 활동 로그에 남는 설명.
  Future<String?> saveMenus(Restaurant r, List<MenuItem> menus, String summary) async {
    r.menus = List.unmodifiable(menus);
    notifyListeners();
    final err = await AiotServer.instance.saveMenus(r.id, r.menus, summary);
    if (err != null) unawaited(refresh());
    return err;
  }

  Future<String?> addMenu(Restaurant r, MenuItem m) => saveMenus(r, [...r.menus, m], '"${m.name}" 추가');

  Future<String?> removeMenu(Restaurant r, MenuItem m) {
    final list = [...r.menus];
    if (!list.remove(m)) return Future.value('메뉴가 그 사이에 바뀌었어요. 다시 시도하세요');
    return saveMenus(r, list, '"${m.name}" 삭제');
  }

  /// [old]와 같은 첫 메뉴를 [next]로 바꿈 (3초 갱신으로 객체가 바뀌어도 값으로 찾음)
  Future<String?> replaceMenu(Restaurant r, MenuItem old, MenuItem next, String summary) {
    final list = [...r.menus];
    final i = list.indexOf(old);
    if (i < 0) return Future.value('메뉴가 그 사이에 바뀌었어요. 다시 시도하세요');
    list[i] = next;
    return saveMenus(r, list, summary);
  }

  // ---- AI 추천 ----

  /// 관리자가 서버에 저장한 값. 저장한 적이 없으면 개발 단계 기본값(오렌지식당 고정).
  AiSettings aiSettings = const AiSettings(fixedRecommendId: 'orange');

  /// 관리자가 슬라이더를 끄는 동안은 서버 값으로 덮어쓰지 않음
  bool holdAi = false;

  String? get fixedRecommendId => aiSettings.fixedRecommendId;
  double get congestionWeight => aiSettings.congestionWeight;
  double get maxDistanceMeters => aiSettings.maxDistanceMeters;

  /// 화면에만 반영 (슬라이더를 끄는 동안). 서버 저장은 [saveAiSettings].
  void updateAiSettings({Object? fixedId = _keep, double? weight, double? maxDistance}) {
    aiSettings = AiSettings(
      fixedRecommendId: fixedId == _keep ? fixedRecommendId : fixedId as String?,
      congestionWeight: weight ?? congestionWeight,
      maxDistanceMeters: maxDistance ?? maxDistanceMeters,
    );
    notifyListeners();
  }

  /// 지금 설정을 서버에 저장 → 사용자 앱 추천에 반영
  Future<String?> saveAiSettings(String summary) async {
    final err = await AiotServer.instance.saveAi(aiSettings, summary);
    holdAi = false;
    if (err != null) unawaited(refresh());
    return err;
  }

  /// 낮을수록 좋은 점수 (혼잡도 · 거리 가중합). 영업 중이 아니면 null.
  double? score(Restaurant r, LatLng from) {
    if (!r.isOpenAt(DateTime.now())) return null;
    final d = const Distance().as(LengthUnit.Meter, from, r.position);
    final dist = (d / maxDistanceMeters).clamp(0.0, 1.0);
    return congestionWeight * r.ratio + (1 - congestionWeight) * dist;
  }

  /// 점수가 좋은 순서 (영업 종료 식당은 맨 뒤)
  List<(Restaurant, double?)> ranking(LatLng from) {
    final list = [for (final r in restaurants) (r, score(r, from))];
    list.sort((a, b) => (a.$2 ?? 99).compareTo(b.$2 ?? 99));
    return list;
  }

  /// AI 추천. 개발 단계 기본값은 [fixedRecommendId] = 오렌지식당 고정.
  /// 고정을 해제하면 [from] 위치 기준 혼잡도 · 거리 점수가 가장 좋은 식당을 고릅니다.
  Restaurant recommend(LatLng from) {
    final fixed = fixedRecommendId;
    if (fixed != null) return byId(fixed);
    return ranking(from).first.$1;
  }
}

const _keep = Object();
