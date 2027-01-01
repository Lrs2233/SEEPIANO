import 'package:midi_waterfall/core/practice/practice_tolerance.dart';
import 'package:test/test.dart';

void main() {
  // tick = 毫秒（tickToSeconds = tick / 1000）
  double msToSec(int t) => t / 1000.0;

  test('30ms 内的 tick 合并成同一个卡点（取最早 tick）', () {
    final gates = groupPracticeGateTicks(
      <int>[0, 10, 20, 40, 100],
      msToSec,
    );
    // 0/10/20 一组（<=30ms from 0）；40 与 0 差 40ms → 新组；100 与 40 差 60 → 新组
    expect(gates, <int>[0, 40, 100]);
  });

  test('30ms 边界：恰好 30ms 仍算同组，31ms 起分开', () {
    expect(groupPracticeGateTicks(<int>[0, 30], msToSec), <int>[0]);
    expect(groupPracticeGateTicks(<int>[0, 31], msToSec), <int>[0, 31]);
  });

  test('chord a 0ms + b 22ms → 同一组', () {
    final gates = groupPracticeGateTicks(<int>[0, 22], msToSec);
    expect(gates.length, 1);
    expect(gates.single, 0);
    expect(practiceTickInGate(22, 0, msToSec), isTrue);
    expect(practiceTickInGate(31, 0, msToSec), isFalse);
  });

  test('同组判断：早于组起点不算；晚 30ms 内算', () {
    expect(practiceTickInGate(5, 10, msToSec), isFalse);
    expect(practiceTickInGate(10, 10, msToSec), isTrue);
    expect(practiceTickInGate(40, 10, msToSec), isTrue);
    expect(practiceTickInGate(41, 10, msToSec), isFalse);
  });

  test('空列表 / 单元素', () {
    expect(groupPracticeGateTicks(<int>[], msToSec), isEmpty);
    expect(groupPracticeGateTicks(<int>[480], msToSec), <int>[480]);
  });
}
