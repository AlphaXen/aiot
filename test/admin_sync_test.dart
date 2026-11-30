import 'package:aiot/admin/admin_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// 서버 이벤트(/api/events) → 관리자 활동 로그 변환
void main() {
  AdminLog log(Map<String, dynamic> e) =>
      AdminStore.logFromEvent({'id': 1, 'created_at': '2026-11-30T03:00:00Z', 'room_id': 'burger', ...e})!;

  test('테스터 · 사용자 앱 · 관리자 이벤트를 구분해 표시', () {
    final enter = log({'type': 'enter', 'payload': {'n': 3}, 'client_id': '6f1c0b9e-uuid'});
    expect((enter.target, enter.message, enter.actor, enter.category), ('뉴욕버거', '입실 3명', '테스터', LogCategory.people));

    final fix = log({'type': 'set_count', 'payload': {'from': 10, 'to': 25}, 'client_id': 'admin-abc'});
    expect((fix.message, fix.actor, fix.level), ('인원 수동 보정 10명 → 25명', '관리자', LogLevel.warning));

    final ghost = log({'type': 'ghost_spawn', 'payload': {'freq': 2437.5, 'table': 2}});
    expect((ghost.level, ghost.category, ghost.actor), (LogLevel.error, LogCategory.spycam, '시스템'));
    expect(ghost.message, contains('2437.5 MHz'));

    final ai = log({'type': 'ai_recommend', 'client_id': 'app-1'});
    expect((ai.actor, ai.category), ('사용자 앱', LogCategory.ai));

    final aiCfg = log({'type': 'ai_update', 'room_id': 'all', 'payload': {'summary': '자동 추천 모드'}});
    expect((aiCfg.target, aiCfg.message), ('AI 추천', '설정 변경 · 자동 추천 모드'));

    final sensor = log({'type': 'sensor_set', 'payload': {'key': 'noise', 'value': 55}});
    expect(sensor.message, '소음 센서 값 고정 → 55 dB');
    expect(log({'type': 'sensor_set', 'payload': {'key': 'co2', 'value': null}}).message, 'CO₂ 센서 자동으로 복귀');
  });
}
