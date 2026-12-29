import 'package:midi_waterfall/core/time_map/time_map.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';
import 'package:test/test.dart';

void main() {
  group('TempoMap', () {
    test('默认 120BPM 换算', () {
      final m = TempoMap(ppq: 480);
      expect(m.tickToSeconds(0), 0);
      expect(m.tickToSeconds(480), closeTo(0.5, 1e-9));
      expect(m.tickToSeconds(960), closeTo(1.0, 1e-9));
    });

    test('变速分段积分', () {
      final m = TempoMap(ppq: 480, tempoList: <TempoEvent>[
        const TempoEvent(0, 0.5), // 120 BPM
        const TempoEvent(960, 1.0), // 60 BPM
      ]);
      expect(m.tickToSeconds(480), closeTo(0.5, 1e-9));
      expect(m.tickToSeconds(960), closeTo(1.0, 1e-9));
      expect(m.tickToSeconds(1440), closeTo(2.0, 1e-9));
    });

    test('缺少 tick 0 速度时补默认 120BPM', () {
      final m = TempoMap(ppq: 480, tempoList: <TempoEvent>[
        const TempoEvent(960, 1.0),
      ]);
      expect(m.tickToSeconds(480), closeTo(0.5, 1e-9));
      expect(m.tickToSeconds(1440), closeTo(2.0, 1e-9));
    });

    test('tick↔秒 往返', () {
      final m = TempoMap(ppq: 480, tempoList: <TempoEvent>[
        const TempoEvent(0, 0.5),
        const TempoEvent(960, 0.25),
      ]);
      for (final t in <int>[0, 1, 480, 720, 960, 1440, 100000]) {
        expect(m.secondsToTick(m.tickToSeconds(t)), t, reason: 'tick=$t');
      }
    });

    test('时间段换算', () {
      final m = TempoMap(ppq: 480, tempoList: <TempoEvent>[
        const TempoEvent(0, 0.5),
        const TempoEvent(960, 1.0),
      ]);
      expect(m.tickRangeToSeconds(0, 960), closeTo(1.0, 1e-9));
      expect(m.tickRangeToSeconds(960, 1440), closeTo(1.0, 1e-9));
    });

    test('barStartTick 与 barAtTick 互逆 / timeSigAt', () {
      final m = TempoMap(
        ppq: 480,
        timeSigList: <TimeSigEvent>[const TimeSigEvent(1920, 3, 4)],
      );
      expect(m.timeSigAt(100).numerator, 4);
      expect(m.timeSigAt(1920).numerator, 3);
      for (final bar in <int>[0, 1, 2, 5]) {
        expect(m.barAtTick(m.barStartTick(bar)), bar, reason: 'bar=$bar');
      }
      expect(m.barStartTick(2), 3360);
    });

    test('4/4 小节边界', () {
      final m = TempoMap(ppq: 480);
      expect(m.barAtTick(0), 0);
      expect(m.barAtTick(1919), 0);
      expect(m.barAtTick(1920), 1);
      expect(m.barAtTick(9600), 5);
    });

    test('变拍号 3/4', () {
      final m = TempoMap(
        ppq: 480,
        timeSigList: <TimeSigEvent>[const TimeSigEvent(1920, 3, 4)],
      );
      expect(m.barAtTick(1920), 1);
      expect(m.barAtTick(3360), 2);
    });

    test('fromMidi 提取 tempo 与拍号', () {
      final file = _buildMidiFile();
      final m = TempoMap.fromMidi(file);
      expect(m.ppq, 480);
      // 轨道 0 含 120BPM 与 3/4；轨道 1 在 tick 960 处变速为 60BPM。
      expect(m.tickToSeconds(960), closeTo(1.0, 1e-9));
      expect(m.timeSigs.first.numerator, 3);
      expect(m.timeSigs.first.denominator, 4);
    });

    test('tempoAtTick / bpmAtTick', () {
      final m = TempoMap(ppq: 480, tempoList: <TempoEvent>[
        const TempoEvent(0, 0.5),
        const TempoEvent(960, 1.0),
      ]);
      expect(m.bpmAtTick(0), closeTo(120, 1e-9));
      expect(m.bpmAtTick(959), closeTo(120, 1e-9));
      expect(m.bpmAtTick(960), closeTo(60, 1e-9));
      expect(m.bpmAtTick(5000), closeTo(60, 1e-9));
    });
  });
}

MidiFile _buildMidiFile() => MidiFile(
      format: 1,
      ppq: 480,
      tracks: <MidiTrack>[
        MidiTrack(events: <MidiEvent>[
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.meta,
              metaType: 0x51,
              metaData: <int>[0x07, 0xA1, 0x20]),
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.meta,
              metaType: 0x58,
              metaData: <int>[3, 2, 24, 8]),
        ]),
        MidiTrack(events: <MidiEvent>[
          MidiEvent(
              tick: 960,
              kind: MidiEventKind.meta,
              metaType: 0x51,
              metaData: <int>[0x0F, 0x42, 0x40]),
        ]),
      ],
    );
