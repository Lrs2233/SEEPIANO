import 'package:midi_waterfall/core/midi/smf_parser.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';
import 'package:test/test.dart';

List<int> _mkVarLen(int v) {
  final out = <int>[];
  var x = v;
  while (true) {
    out.insert(0, x & 0x7F);
    x >>= 7;
    if (x == 0) break;
  }
  for (var i = 0; i < out.length - 1; i++) {
    out[i] |= 0x80;
  }
  return out;
}

List<int> _u32(int v) =>
    <int>[(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF];

/// 构造 Format 1、2 轨道、PPQ=480 的最小合法文件：
/// 轨道 0：tempo(120BPM) + 4/4 + EOT；轨道 1：含 running status 与 vel0 的 NoteOn/Off。
List<int> buildFormat1() {
  final b = <int>[];
  b.addAll('MThd'.codeUnits);
  b.addAll(
      <int>[0, 0, 0, 6, 0, 1, 0, 2, 0x01, 0xE0]); // format1, 2 tracks, ppq 480

  final t0 = <int>[];
  t0.addAll(_mkVarLen(0));
  t0.addAll(<int>[0xFF, 0x51, 0x03, 0x07, 0xA1, 0x20]); // 500000 us/quarter
  t0.addAll(_mkVarLen(0));
  t0.addAll(<int>[0xFF, 0x58, 0x04, 4, 2, 24, 8]); // 4/4
  t0.addAll(_mkVarLen(0));
  t0.addAll(<int>[0xFF, 0x2F, 0x00]); // EOT
  b.addAll('MTrk'.codeUnits);
  b.addAll(_u32(t0.length));
  b.addAll(t0);

  final t1 = <int>[];
  t1.addAll(_mkVarLen(0));
  t1.addAll(<int>[0x90, 60, 100]); // NoteOn C4
  t1.addAll(_mkVarLen(480));
  t1.addAll(<int>[60, 0]); // running status + vel0 -> NoteOff
  t1.addAll(_mkVarLen(0));
  t1.addAll(<int>[0x90, 64, 90]); // NoteOn E4
  t1.addAll(_mkVarLen(480));
  t1.addAll(<int>[0x80, 64, 0]); // NoteOff E4
  t1.addAll(_mkVarLen(0));
  t1.addAll(<int>[0xFF, 0x2F, 0x00]);
  b.addAll('MTrk'.codeUnits);
  b.addAll(_u32(t1.length));
  b.addAll(t1);
  return b;
}

void main() {
  group('parseMidiFile', () {
    test('解析 Format 1 与 running status / vel0 noteoff', () {
      final f = parseMidiFile(buildFormat1());
      expect(f.format, 1);
      expect(f.ppq, 480);
      expect(f.trackCount, 2);
      expect(f.smpte, isFalse);

      final meta = f.tracks[0].events;
      expect(meta[0].metaType, 0x51);
      expect(meta[0].metaData, <int>[0x07, 0xA1, 0x20]);
      expect(meta[1].metaType, 0x58);

      final t1 = f.tracks[1].events;
      expect(t1[0].kind, MidiEventKind.noteOn);
      expect(t1[0].tick, 0);
      expect(t1[0].note, 60);
      expect(t1[0].velocity, 100);
      expect(t1[1].kind, MidiEventKind.noteOff);
      expect(t1[1].tick, 480);
      expect(t1[1].note, 60);
      expect(t1[2].kind, MidiEventKind.noteOn);
      expect(t1[2].tick, 480);
      expect(t1[2].note, 64);
      expect(t1[3].kind, MidiEventKind.noteOff);
      expect(t1[3].tick, 960);
      expect(t1[4].metaType, 0x2F); // EndOfTrack
    });

    test('非法文件头给出明确错误', () {
      expect(() => parseMidiFile(List<int>.filled(32, 0)),
          throwsA(isA<MidiFormatException>()));
    });

    test('截断文件抛出异常', () {
      expect(
        () => parseMidiFile(buildFormat1().sublist(0, 20)),
        throwsA(isA<MidiFormatException>()),
      );
    });

    test('SMPTE 时间格式可解析并标记', () {
      final b = <int>[];
      b.addAll('MThd'.codeUnits);
      b.addAll(<int>[0, 0, 0, 6, 0, 1, 0, 0, 0xE7, 0x28]); // SMPTE division
      final f = parseMidiFile(b);
      expect(f.smpte, isTrue);
      expect(f.ppq, 0);
      expect(f.trackCount, 0);
    });
  });
}
