import 'package:flutter/material.dart';

import '../../shared/aiot_server.dart';
import '../../shared/restaurant.dart';
import '../admin_store.dart';
import '../admin_theme.dart';
import '../widgets/common.dart';

/// 센서룸 테스터(식당별 출입 카운터 · 환경 센서 · 환기 장치 · 몰카 RF 탐지)의 실시간 상태.
/// 환기 켜고 끄기 · 환경 센서 값 고정은 서버에 저장되어 테스터 화면과 사용자 앱 '공부 공간'에 바로 반영됩니다.
class SensorsPage extends StatefulWidget {
  const SensorsPage({super.key});

  @override
  State<SensorsPage> createState() => _SensorsPageState();
}

class _SensorsPageState extends State<SensorsPage> {
  String _restaurant = 'all';
  String _status = 'all';

  @override
  Widget build(BuildContext context) {
    final t = AdminTokens.of(context);
    final a = AdminStore.instance;
    final st = RestaurantStore.instance;
    final devices = a.devices;
    final offline = devices.where((d) => !d.online).length;
    final envOk = st.restaurants.where(a.envOnline).length;
    final planted = AiotServer.instance.planted.length;
    final list = devices.where((d) {
      if (_restaurant != 'all' && d.restaurant.id != _restaurant) return false;
      if (_status == 'online' && !d.online) return false;
      if (_status == 'offline' && d.online) return false;
      if (_status == 'alert' && !d.alert) return false;
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeader(
          title: 'IoT 센서',
          description: '센서룸 테스터의 식당별 장치 상태 · 환기와 환경 센서 값을 여기서 바꾸면 테스터와 사용자 앱에 바로 반영됩니다',
          actions: [
            OutlinedButton.icon(
              onPressed: () async {
                await AiotServer.instance.refresh();
                if (context.mounted) toast(context, '장치 상태를 새로 불러왔어요');
              },
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('새로고침'),
            ),
          ],
        ),
        ResponsiveGrid(
          minItemWidth: 220,
          children: [
            StatTile(label: '전체 장치', value: '${devices.length}', unit: '개', icon: Icons.sensors_rounded),
            StatTile(
              label: '연결됨',
              value: '${devices.length - offline}',
              unit: '/ ${devices.length}',
              icon: Icons.wifi_rounded,
              iconColor: AdminTokens.good,
              footnote: offline == 0
                  ? const StatusBadge(label: '모두 정상', color: AdminTokens.good, icon: Icons.check_circle_rounded)
                  : StatusBadge(label: '신호 없음 $offline개', color: AdminTokens.critical, icon: Icons.cancel_rounded),
            ),
            StatTile(
              label: '환경 센서 수신',
              value: '$envOk',
              unit: '/ ${st.restaurants.length}',
              icon: Icons.thermostat_rounded,
              iconColor: AdminTokens.ai,
              footnote: Text('${AdminStore.envTimeout.inSeconds}초 안에 값이 오면 정상', style: TextStyle(fontSize: 12.5, color: t.textMuted)),
            ),
            StatTile(
              label: '몰카 의심 신호',
              value: '$planted',
              unit: '곳',
              icon: Icons.videocam_off_rounded,
              iconColor: planted == 0 ? AdminTokens.good : AdminTokens.critical,
              footnote: Text('사용자 앱에서 수거하면 해제', style: TextStyle(fontSize: 12.5, color: t.textMuted)),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilterDropdown<String>(
              label: '식당',
              value: _restaurant,
              items: {'all': '모든 식당', for (final r in st.restaurants) r.id: r.name},
              onChanged: (v) => setState(() => _restaurant = v),
            ),
            FilterDropdown<String>(
              label: '상태',
              value: _status,
              items: const {'all': '모든 상태', 'online': '연결됨', 'offline': '신호 없음', 'alert': '확인 필요'},
              onChanged: (v) => setState(() => _status = v),
            ),
            Text('${list.length}개 표시', style: TextStyle(color: t.textMuted, fontSize: 13)),
          ],
        ),
        const SizedBox(height: 12),
        Panel(
          padding: EdgeInsets.zero,
          child: HScroll(
            minWidth: 1000,
            child: AdminTable(
              columns: const ['장치', '식당', '종류', '연결', '현재 값', '마지막 신호', ''],
              flex: const [20, 10, 12, 10, 26, 10, 12],
              emptyText: '조건에 맞는 장치가 없습니다',
              rows: [
                for (final d in list)
                  [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: (d.alert ? AdminTokens.critical : AdminTokens.accent).withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(d.kind.icon, size: 18, color: d.alert ? AdminTokens.critical : AdminTokens.accent),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            d.name,
                            style: TextStyle(fontWeight: FontWeight.w700, color: t.text),
                          ),
                        ),
                      ],
                    ),
                    Text(d.restaurant.name, style: TextStyle(color: t.textSub, fontSize: 13)),
                    Text(d.kind.label, style: TextStyle(color: t.textSub, fontSize: 13)),
                    d.online
                        ? const StatusBadge(label: '연결됨', color: AdminTokens.good, icon: Icons.check_circle_rounded)
                        : const StatusBadge(label: '신호 없음', color: AdminTokens.critical, icon: Icons.cancel_rounded),
                    Text(
                      d.status,
                      style: TextStyle(
                        fontSize: 13,
                        color: d.alert ? AdminTokens.critical : t.text,
                        fontWeight: d.alert ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    Text(d.lastSeen == null ? '-' : timeAgo(d.lastSeen!), style: TextStyle(color: t.textMuted, fontSize: 13)),
                    Row(mainAxisSize: MainAxisSize.min, children: [?_action(context, d)]),
                  ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget? _action(BuildContext context, Device d) {
    final srv = AiotServer.instance;
    switch (d.kind) {
      case DeviceKind.vent:
        final on = srv.byRestaurant(d.restaurant.id)?.vent == true;
        return TextButton(
          onPressed: () async {
            final err = await srv.setVent(d.restaurant.id, !on);
            if (context.mounted) toast(context, err ?? '${d.restaurant.name} 환기 장치를 ${on ? '껐어요' : '켰어요'}');
          },
          child: Text(on ? '끄기' : '켜기'),
        );
      case DeviceKind.env:
        return TextButton(onPressed: () => _envDialog(context, d.restaurant), child: const Text('값 조절'));
      case DeviceKind.counter:
      case DeviceKind.rf:
        return null;
    }
  }

  /// 환경 센서 값 고정 · 자동 복귀 (테스터의 슬라이더와 같은 기능)
  void _envDialog(BuildContext context, Restaurant r) {
    final room = AiotServer.instance.byRestaurant(r.id);
    final env = r.env;
    final fixed = <String, bool>{for (final k in AdminStore.sensorKeys) k: room?.sensorOverride.containsKey(k) ?? false};
    final values = <String, double>{
      for (final k in AdminStore.sensorKeys)
        k: room?.sensorOverride[k] ?? (env == null ? AdminStore.sensorRange[k]!.$1 : AdminStore.envValue(env, k)),
    };
    final initialFixed = Map.of(fixed), initialValues = Map.of(values);
    final outer = context;

    showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          final t = AdminTokens.of(context);
          return AlertDialog(
            title: Text('${r.name} 환경 센서'),
            content: SizedBox(
              width: 460,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '고정한 값은 센서룸 테스터가 보내는 값 대신 쓰이고, 사용자 앱 "공부 공간" 쾌적도에 반영됩니다. 고정을 끄면 테스터 값으로 돌아갑니다.',
                    style: TextStyle(color: t.textMuted, fontSize: 13),
                  ),
                  const SizedBox(height: 12),
                  for (final k in AdminStore.sensorKeys) ...[
                    Row(
                      children: [
                        SizedBox(
                          width: 54,
                          child: Text(
                            AdminStore.sensorLabel(k),
                            style: TextStyle(fontWeight: FontWeight.w700, color: t.text),
                          ),
                        ),
                        Expanded(
                          child: Slider(
                            value: values[k]!.clamp(AdminStore.sensorRange[k]!.$1, AdminStore.sensorRange[k]!.$2),
                            min: AdminStore.sensorRange[k]!.$1,
                            max: AdminStore.sensorRange[k]!.$2,
                            onChanged: fixed[k]! ? (v) => setState(() => values[k] = k == 'temp' ? (v * 10).round() / 10 : v.roundToDouble()) : null,
                          ),
                        ),
                        SizedBox(
                          width: 76,
                          child: Text(AdminStore.sensorValue(k, values[k]!), style: TextStyle(fontSize: 13, color: t.text)),
                        ),
                        Switch(value: fixed[k]!, onChanged: (v) => setState(() => fixed[k] = v)),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
              FilledButton(
                onPressed: () async {
                  Navigator.pop(context);
                  final srv = AiotServer.instance;
                  final errors = <String>[];
                  var changed = 0;
                  for (final k in AdminStore.sensorKeys) {
                    final String? err;
                    if (fixed[k]!) {
                      if (initialFixed[k]! && initialValues[k] == values[k]) continue;
                      err = await srv.setSensor(r.id, k, values[k]);
                    } else {
                      if (!initialFixed[k]!) continue;
                      err = await srv.setSensor(r.id, k, null);
                    }
                    changed++;
                    if (err != null) errors.add('${AdminStore.sensorLabel(k)}: $err');
                  }
                  if (!outer.mounted) return;
                  toast(
                    outer,
                    errors.isNotEmpty
                        ? '일부 저장 실패 · ${errors.join(', ')}'
                        : (changed == 0 ? '바뀐 값이 없어요' : '${r.name} 환경 센서 $changed개를 바꿨어요 · 테스터와 사용자 앱에 반영됩니다'),
                  );
                },
                child: const Text('적용'),
              ),
            ],
          );
        },
      ),
    );
  }
}
