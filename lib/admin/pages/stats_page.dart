import 'package:flutter/material.dart';

import '../../shared/aiot_server.dart';
import '../../shared/restaurant.dart';
import '../admin_store.dart';
import '../admin_theme.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import 'overview_page.dart';

class StatsPage extends StatefulWidget {
  const StatsPage({super.key});

  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  String _id = 'all';

  @override
  Widget build(BuildContext context) {
    final t = AdminTokens.of(context);
    final st = RestaurantStore.instance;
    final a = AdminStore.instance;
    final rs = st.restaurants;
    final labels = a.dayLabels;
    final now = DateTime.now().hour;

    final weekly = _id == 'all' ? List.generate(7, (i) => rs.fold(0.0, (s, r) => s + a.visitorsOf(r.id)[i])) : a.visitorsOf(_id);
    final hourly = _id == 'all' ? OverviewPage.campusHourly(rs) : a.hourlyOf(st.byId(_id));
    final hours = hourly.keys.toList()..sort();
    final weekTotal = weekly.fold(0.0, (s, v) => s + v);
    final selectedName = _id == 'all' ? '전체 식당' : st.byId(_id).name;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeader(
          title: '이용 통계',
          description: a.statsError ??
              (a.statsLoaded
                  ? '센서룸 서버의 입실 기록 · 1분 단위 인원 기록으로 집계 (1분마다 갱신) · 이용률은 센서 기반 추정 인원 기준'
                    '${a.hasLiveHourly ? '' : ' · 시간대별 이용률은 기록이 쌓이기 전까지 예시 패턴(합성 데이터) 표시'}'
                  : '서버에서 통계를 불러오는 중…'),
          actions: [
            OutlinedButton.icon(
              onPressed: a.loadStats,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('새로고침'),
            ),
            FilterDropdown<String>(
              label: '식당',
              value: _id,
              items: {'all': '전체 식당', for (final r in rs) r.id: r.name},
              onChanged: (v) => setState(() => _id = v),
            ),
          ],
        ),
        ResponsiveGrid(
          minItemWidth: 230,
          children: [
            StatTile(label: '오늘 방문자', value: weekly.last.toStringAsFixed(0), unit: '명', icon: Icons.login_rounded),
            StatTile(label: '최근 7일 합계', value: weekTotal.toStringAsFixed(0), unit: '명', icon: Icons.calendar_month_outlined),
            StatTile(
              label: '일 평균',
              value: (weekTotal / 7).toStringAsFixed(0),
              unit: '명',
              icon: Icons.show_chart_rounded,
              iconColor: AdminTokens.ai,
            ),
            StatTile(
              label: '가장 붐비는 시간',
              value: '${_peak(hourly)}시',
              icon: Icons.schedule_rounded,
              iconColor: AdminTokens.critical,
              footnote: Text('평균 이용률 ${((hourly[_peak(hourly)] ?? 0) * 100).round()}%', style: TextStyle(fontSize: 12.5, color: t.textMuted)),
            ),
          ],
        ),
        const SizedBox(height: 16),
        TwoCol(
          left: Panel(
            title: '일별 방문자',
            subtitle: '$selectedName · 최근 7일 (명)',
            child: BarChart(values: weekly, labels: labels, unit: '명'),
          ),
          right: Panel(
            title: '시간대별 평균 이용률 (추정)',
            subtitle: '$selectedName · 막대 색 = 혼잡도 단계${a.hasLiveHourly ? '' : ' · 예시 패턴(합성)'}',
            child: BarChart(
              values: [for (final h in hours) hourly[h]! * 100],
              labels: [for (final h in hours) '$h'],
              unit: '%',
              highlightLast: false,
              highlightIndex: hours.contains(now) ? hours.indexOf(now) : null,
              colorOf: (i) => Congestion.fromRatio(hourly[hours[i]]!).color,
            ),
          ),
        ),
        const SizedBox(height: 16),
        _EstimatePanel(eval: a.estimateEval),
        const SizedBox(height: 16),
        _RuleLogPanel(entries: a.ruleLog),
        const SizedBox(height: 16),
        Panel(
          title: '식당별 요약',
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          child: HScroll(
            minWidth: 760,
            child: AdminTable(
              columns: const ['식당', '오늘 방문자', '7일 합계', '일 평균', '피크 시간', '좌석', '현재 혼잡도'],
              flex: const [18, 11, 11, 10, 10, 9, 12],
              onRowTap: (i) => setState(() => _id = rs[i].id),
              rows: [
                for (final r in rs)
                  () {
                    final w = a.visitorsOf(r.id);
                    final total = w.fold(0.0, (s, v) => s + v);
                    return [
                      Row(
                        children: [
                          RestaurantAvatar(restaurant: r, size: 30),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              r.name,
                              style: TextStyle(fontWeight: FontWeight.w700, color: t.text),
                            ),
                          ),
                        ],
                      ),
                      Text('${w.last.round()}명', style: TextStyle(color: t.text, fontSize: 13)),
                      Text('${total.round()}명', style: TextStyle(color: t.text, fontSize: 13)),
                      Text('${(total / 7).round()}명', style: TextStyle(color: t.textSub, fontSize: 13)),
                      Text('${_peak(a.hourlyOf(r))}시', style: TextStyle(color: t.textSub, fontSize: 13)),
                      Text('${r.seats}석', style: TextStyle(color: t.textSub, fontSize: 13)),
                      CongestionBadge(r.congestion),
                    ];
                  }(),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static int _peak(Map<int, double> m) => m.isEmpty ? 12 : m.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
}

/// 인원 추정 성능 (CLAUDE.md 규칙 6): MAE · 분모 · NMAE · 표본 수 · 기준선을 같은 표본으로 함께 표시
class _EstimatePanel extends StatelessWidget {
  const _EstimatePanel({required this.eval});
  final Map<String, dynamic>? eval;

  @override
  Widget build(BuildContext context) {
    final t = AdminTokens.of(context);
    final st = RestaurantStore.instance;
    final rooms = (eval?['rooms'] as Map?)?.cast<String, dynamic>() ?? const {};
    final srv = AiotServer.instance;
    String pct(Object? v) => v is num ? '${(v * 100).toStringAsFixed(1)}%' : '–';
    String num4(Object? v) => v is num ? v.toStringAsFixed(2) : '–';
    List<Widget> row(String name, Map<String, dynamic>? m) {
      final n = (m?['n'] as num?)?.toInt() ?? 0;
      final better = m?['better_than_baseline'];
      return [
        Text(name, style: TextStyle(fontWeight: FontWeight.w700, color: t.text)),
        Text('$n', style: TextStyle(color: t.text, fontSize: 13)),
        Text(n == 0 ? '–' : '${num4(m?['mae'])}명', style: TextStyle(color: t.text, fontSize: 13)),
        Text(n == 0 ? '–' : '${num4(m?['mean_true'])}명', style: TextStyle(color: t.textSub, fontSize: 13)),
        Text(n == 0 ? '–' : pct(m?['nmae']), style: TextStyle(color: t.text, fontSize: 13)),
        Text(n == 0 ? '–' : pct(m?['baseline_nmae']), style: TextStyle(color: t.textSub, fontSize: 13)),
        Text(n == 0 ? '표본 없음' : (better == true ? '기준선보다 나음' : '기준선보다 못함'), style: TextStyle(color: t.textSub, fontSize: 12.5)),
      ];
    }

    return Panel(
      title: '인원 추정 성능 (최근 24시간)',
      subtitle: '1분 표본 중 정답(테스터 투입 인원)과 센서 기반 추정이 모두 있는 같은 행으로 비교 · 기준선 = 식당 평균 인원으로 늘 찍기 · 합성 데이터',
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      child: eval == null
          ? Text('서버에서 추정 성능을 받지 못했어요 (데이터 없음)', style: TextStyle(color: t.textMuted))
          : HScroll(
              minWidth: 760,
              child: AdminTable(
                columns: const ['식당', '표본 n', 'MAE', '분모(정답 평균)', 'NMAE', '기준선 NMAE', '비교'],
                flex: const [16, 9, 11, 14, 10, 13, 15],
                rows: [
                  row('전체', (eval!['all'] as Map?)?.cast<String, dynamic>()),
                  for (final e in rooms.entries) row(st.byId(srv.restaurantIdOf(e.key)).name, (e.value as Map?)?.cast<String, dynamic>()),
                ],
              ),
            ),
    );
  }
}

/// 규칙 평가 로그 (CLAUDE.md 규칙 8): 상태가 바뀐 시점마다, 발동한 규칙과 발동하지 않은 규칙을 모두 보여 줌
class _RuleLogPanel extends StatelessWidget {
  const _RuleLogPanel({required this.entries});
  final List<Map<String, dynamic>> entries;

  @override
  Widget build(BuildContext context) {
    final t = AdminTokens.of(context);
    final st = RestaurantStore.instance;
    final srv = AiotServer.instance;
    return Panel(
      title: '자동화 규칙 로그',
      subtitle: '규칙 결과가 바뀐 시점 · 최근 20건 · 알림은 메시지만 (학생식당 습도 환기만 실제 서보 제어)',
      child: entries.isEmpty
          ? Text('아직 기록이 없어요 (발동 없음도 1분마다 서버에 기록됩니다)', style: TextStyle(color: t.textMuted))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final e in entries) ...[
                  Text(
                    '${DateTime.tryParse(e['at'] as String? ?? '')?.toLocal().toString().substring(0, 19) ?? '-'} · '
                    '${st.byId(srv.restaurantIdOf(e['room_id'] as String? ?? '')).name}',
                    style: TextStyle(fontWeight: FontWeight.w700, color: t.text, fontSize: 13),
                  ),
                  for (final l in (e['logs'] as List? ?? const []).cast<Map>())
                    Padding(
                      padding: const EdgeInsets.only(left: 10, top: 2),
                      child: Text(
                        '${l['fired'] == true ? '● 발동' : '○ 미발동'} · ${l['rule']} · ${l['reason']}',
                        style: TextStyle(fontSize: 12, color: l['fired'] == true ? t.text : t.textMuted),
                      ),
                    ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
    );
  }
}
