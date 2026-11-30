import 'package:flutter/material.dart';

import '../../shared/restaurant.dart';
import '../admin_app.dart';
import '../admin_store.dart';
import '../admin_theme.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';

class OverviewPage extends StatelessWidget {
  const OverviewPage({super.key, required this.onNavigate});
  final void Function(int index) onNavigate;

  /// 좌석 수로 가중한 캠퍼스 전체 시간대별 평균 이용률
  /// 서버에 쌓인 1분 단위 인원 기록 기준 (기록이 없는 식당은 기본 패턴). 영업 시간 10~20시 + 기록이 있는 시간.
  static Map<int, double> campusHourly(List<Restaurant> rs) {
    final a = AdminStore.instance;
    final byR = {for (final r in rs) r: a.hourlyOf(r)};
    final hours = {for (var h = 10; h <= 20; h++) h, for (final m in byR.values) ...m.keys}.toList()..sort();
    final out = <int, double>{};
    for (final h in hours) {
      var sum = 0.0, seats = 0;
      for (final r in rs) {
        final v = byR[r]![h];
        if (v == null) continue;
        sum += v * r.seats;
        seats += r.seats;
      }
      out[h] = seats == 0 ? 0 : sum / seats;
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final t = AdminTokens.of(context);
    final st = RestaurantStore.instance;
    final a = AdminStore.instance;
    final now = DateTime.now();
    final rs = st.restaurants;
    final open = rs.where((r) => r.isOpenAt(now)).length;
    final veryBusy = rs.where((r) => r.congestion == Congestion.veryBusy).toList();
    final alerts = a.alerts;
    final devices = a.devices;
    final offline = devices.where((d) => !d.online).toList();
    final ai = a.weeklyAiRequests.length >= 2 ? a.weeklyAiRequests : const [0.0, 0.0];
    final aiToday = ai.last;
    final aiYesterday = ai[ai.length - 2];
    final activity = a.logs.where((l) => l.category != LogCategory.people).take(6).toList();
    final aiDiff = aiYesterday == 0 ? 0 : ((aiToday - aiYesterday) / aiYesterday * 100).round();
    final hourly = campusHourly(rs);
    final hours = hourly.keys.toList();
    final fixed = st.fixedRecommendId == null ? null : st.byId(st.fixedRecommendId!);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeader(
          title: '대시보드',
          description: '캠퍼스 식당 ${rs.length}곳의 실시간 혼잡도와 이용 현황 · ${_hhmm(st.updatedAt)} 기준',
          actions: [
            OutlinedButton.icon(
              onPressed: () => onNavigate(AdminNav.logs),
              icon: const Icon(Icons.receipt_long_outlined, size: 18),
              label: const Text('로그 보기'),
            ),
            FilledButton.icon(
              onPressed: () => onNavigate(AdminNav.menus),
              icon: const Icon(Icons.restaurant_menu_rounded, size: 18),
              label: const Text('오늘의 메뉴 관리'),
            ),
          ],
        ),
        ResponsiveGrid(
          minItemWidth: 230,
          children: [
            StatTile(
              label: '현재 이용 인원 (추정)',
              value: st.totalOccupied == null ? '데이터 없음' : '${st.totalOccupied}',
              unit: st.totalOccupied == null ? '' : '명 / ${st.totalSeatsKnown}석',
              icon: Icons.groups_rounded,
              footnote: Text(
                st.totalOccupied == null || st.totalSeatsKnown == 0
                    ? '센서 기반 추정값이 아직 없어요'
                    : '추정 좌석 사용률 ${(st.totalOccupied! / st.totalSeatsKnown * 100).round()}%'
                      '${st.missingEstimates > 0 ? ' · ${st.missingEstimates}곳 데이터 없음(합계에서 제외)' : ''}',
                style: TextStyle(fontSize: 12.5, color: t.textMuted),
              ),
            ),
            StatTile(
              label: '운영 중 식당',
              value: '$open',
              unit: '/ ${rs.length}곳',
              icon: Icons.storefront_outlined,
              iconColor: AdminTokens.good,
              footnote: veryBusy.isEmpty
                  ? const StatusBadge(label: '매우 혼잡 없음', color: AdminTokens.good, icon: Icons.check_circle_rounded)
                  : StatusBadge(label: '매우 혼잡 ${veryBusy.length}곳', color: AdminTokens.critical, icon: Icons.warning_rounded),
            ),
            StatTile(
              label: '오늘 AI 추천',
              value: aiToday.toStringAsFixed(0),
              unit: '회',
              icon: Icons.auto_awesome,
              iconColor: AdminTokens.ai,
              footnote: Text('어제 대비 ${aiDiff >= 0 ? '+' : ''}$aiDiff%', style: TextStyle(fontSize: 12.5, color: t.textMuted)),
            ),
            StatTile(
              label: 'IoT 장치',
              value: '${devices.length - offline.length}',
              unit: '/ ${devices.length}',
              icon: Icons.sensors_rounded,
              iconColor: offline.isEmpty ? AdminTokens.good : AdminTokens.critical,
              footnote: offline.isEmpty
                  ? const StatusBadge(label: '모두 연결됨', color: AdminTokens.good, icon: Icons.check_circle_rounded)
                  : StatusBadge(label: '신호 없음 ${offline.length}개', color: AdminTokens.critical, icon: Icons.cancel_rounded),
            ),
          ],
        ),
        const SizedBox(height: 16),
        TwoCol(
          left: Panel(
            title: '식당별 실시간 혼잡도',
            subtitle: '센서룸 출입 카운터 실시간 인원 (3초마다 갱신)',
            trailing: TextButton(onPressed: () => onNavigate(AdminNav.restaurants), child: const Text('관리')),
            child: Column(
              children: [
                for (final r in rs) _LiveRow(restaurant: r, onTap: () => onNavigate(AdminNav.restaurants)),
                const SizedBox(height: 8),
                const _Legend(),
              ],
            ),
          ),
          right: Panel(
            title: '확인 필요',
            subtitle: '조치가 필요한 항목',
            child: Column(
              children: [
                for (final al in alerts)
                  AlertRow(
                    icon: al.icon,
                    color: al.level == LogLevel.error ? AdminTokens.critical : AdminTokens.warning,
                    title: al.title,
                    detail: al.detail,
                    action: al.restaurant == null
                        ? null
                        : TextButton(
                            onPressed: () => onNavigate(al.icon == Icons.groups_rounded ? AdminNav.restaurants : AdminNav.sensors),
                            child: const Text('보기'),
                          ),
                  ),
                if (alerts.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text('모든 항목이 정상입니다', style: TextStyle(color: t.textMuted)),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        TwoCol(
          left: Panel(
            title: '시간대별 평균 이용률',
            subtitle: a.hasLiveHourly ? '캠퍼스 전체 · 최근 7일 서버 기록 · 좌석 수 가중 평균 (%)' : '캠퍼스 전체 · 기록 수집 중 (기본 패턴 표시) (%)',
            child: BarChart(
              values: [for (final h in hours) hourly[h]! * 100],
              labels: [for (final h in hours) '$h시'],
              unit: '%',
              highlightIndex: hours.contains(now.hour) ? hours.indexOf(now.hour) : null,
              highlightLast: false,
              colorOf: (i) => Congestion.fromRatio(hourly[hours[i]]!).color,
            ),
          ),
          right: Panel(
            title: 'AI 추천 현황',
            subtitle: '오늘 사용자 앱에서 추천된 식당',
            trailing: TextButton(onPressed: () => onNavigate(AdminNav.ai), child: const Text('설정')),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (fixed != null) ...[
                  StatusBadge(label: '개발 모드 · ${fixed.name} 고정', color: AdminTokens.ai, icon: Icons.push_pin_rounded),
                  const SizedBox(height: 12),
                ],
                HorizontalBars(
                  unit: '회',
                  items: [
                    for (final r in rs)
                      (
                        r.name,
                        r.icon as IconData?,
                        (a.aiToday[r.id] ?? 0).toDouble(),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        TwoCol(
          left: Panel(
            title: '최근 활동',
            trailing: TextButton(onPressed: () => onNavigate(AdminNav.logs), child: const Text('전체 보기')),
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Column(
              children: [
                if (activity.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(a.logsLoaded ? '아직 기록이 없습니다' : '서버에서 기록을 불러오는 중…', style: TextStyle(color: t.textMuted)),
                  ),
                for (final l in activity)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        SizedBox(width: 72, child: StatusBadge.log(l.level)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: l.target,
                                  style: TextStyle(fontWeight: FontWeight.w700, color: t.text),
                                ),
                                TextSpan(
                                  text: '  ${l.message}',
                                  style: TextStyle(color: t.textSub),
                                ),
                              ],
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text('${l.actor} · ${timeAgo(l.time)}', style: TextStyle(fontSize: 12, color: t.textMuted)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          right: Panel(
            title: '오늘 방문자',
            subtitle: '출입 카운터 누적 (명)',
            trailing: TextButton(onPressed: () => onNavigate(AdminNav.stats), child: const Text('통계')),
            child: HorizontalBars(unit: '명', items: [for (final r in rs) (r.name, r.icon as IconData?, a.visitorsOf(r.id).last)]),
          ),
        ),
      ],
    );
  }
}

String _hhmm(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class _LiveRow extends StatelessWidget {
  const _LiveRow({required this.restaurant, required this.onTap});
  final Restaurant restaurant;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = AdminTokens.of(context);
    final r = restaurant;
    final open = r.isOpenAt(DateTime.now());
    final status = Text(
      '${r.seatLine} · ${open ? '대기 ${r.waitText}' : '영업 종료'}'
      '${r.estError == null ? '' : ' · 정답 ${r.trueCount}명 · 오차 ${r.estError! > 0 ? '+' : ''}${r.estError}명'}'
      '${r.sensorOnline && !r.estStale ? '' : ' · ${r.estAtText}'}',
      style: TextStyle(fontSize: 12, color: r.sensorOnline ? t.textMuted : AdminTokens.critical),
    );
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          r.name,
          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: t.text),
        ),
        Text(r.place, style: TextStyle(fontSize: 12, color: t.textMuted)),
      ],
    );
    return LayoutBuilder(
      builder: (context, c) {
        final compact = c.maxWidth < 520;
        return InkWell(
          borderRadius: BorderRadius.circular(12),
          hoverColor: t.hover,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            child: Row(
              children: [
                RestaurantAvatar(restaurant: r, size: 44),
                const SizedBox(width: 14),
                if (!compact) SizedBox(width: 140, child: title),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (compact) ...[title, const SizedBox(height: 6)],
                      OccupancyBar(ratio: r.ratio, height: 10),
                      const SizedBox(height: 5),
                      status,
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                CongestionBadge(r.congestion),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) {
    final t = AdminTokens.of(context);
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            for (final c in Congestion.values)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: c.color, width: 2.5),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(c.label, style: TextStyle(fontSize: 12, color: t.textMuted)),
                ],
              ),
          ],
        ),
        Text('추정 인원 기준 · 여유 ≤ 40% < 보통 ≤ 60% < 혼잡 ≤ 80% < 매우 혼잡', style: TextStyle(fontSize: 12, color: t.textMuted)),
      ],
    );
  }
}
