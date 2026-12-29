/// 内置演示曲（程序化生成，无版权问题）：欢乐颂开头 + 左手分解和弦伴奏。
library;

import '../document/song.dart';
import '../midi/smf_types.dart';

/// 构建演示 Song（PPQ=480，120BPM，约 8 秒）。
Song buildDemoSong() {
  final melodyEvents = <MidiEvent>[];
  // 欢乐颂开头（右手）：E E F G G F E D C C D E E D D
  const melody = <int>[
    64,
    64,
    65,
    67,
    67,
    65,
    64,
    62,
    60,
    60,
    62,
    64,
    64,
    62,
    62
  ];
  var tick = 0;
  for (final key in melody) {
    melodyEvents.add(MidiEvent(
      tick: tick,
      kind: MidiEventKind.noteOn,
      channel: 0,
      note: key,
      velocity: 96,
      track: 1,
    ));
    melodyEvents.add(MidiEvent(
      tick: tick + 400,
      kind: MidiEventKind.noteOff,
      channel: 0,
      note: key,
      track: 1,
    ));
    tick += 480;
  }

  // 左手分解和弦：C 大调 I-V-vi-IV 分解。
  final bassEvents = <MidiEvent>[];
  const bass = <List<int>>[
    <int>[48, 52, 55],
    <int>[43, 47, 50],
    <int>[45, 48, 52],
    <int>[41, 45, 48],
  ];
  for (var bar = 0; bar < bass.length; bar++) {
    for (var i = 0; i < 3; i++) {
      final key = bass[bar][i];
      final t = bar * 1920 + i * 640;
      bassEvents.add(MidiEvent(
        tick: t,
        kind: MidiEventKind.noteOn,
        channel: 1,
        note: key,
        velocity: 80,
        track: 2,
      ));
      bassEvents.add(MidiEvent(
        tick: t + 560,
        kind: MidiEventKind.noteOff,
        channel: 1,
        note: key,
        track: 2,
      ));
    }
  }

  final file = MidiFile(
    format: 1,
    ppq: 480,
    tracks: <MidiTrack>[
      MidiTrack(events: <MidiEvent>[
        MidiEvent(
          tick: 0,
          kind: MidiEventKind.meta,
          metaType: 0x51,
          metaData: <int>[0x07, 0xA1, 0x20], // 120 BPM
        ),
      ]),
      MidiTrack(events: melodyEvents),
      MidiTrack(events: bassEvents),
    ],
  );
  return SongBuilder.build(file);
}
