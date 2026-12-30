import 'package:midi_waterfall/app/settings.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';
import 'package:test/test.dart';

Song _songWithVelocities(List<int> vels) {
  final events = <MidiEvent>[];
  for (var i = 0; i < vels.length; i++) {
    final tick = i * 480;
    events.add(MidiEvent(
        tick: tick,
        kind: MidiEventKind.noteOn,
        channel: 0,
        note: 48 + i,
        velocity: vels[i]));
    events.add(MidiEvent(
        tick: tick + 240,
        kind: MidiEventKind.noteOff,
        channel: 0,
        note: 48 + i));
  }
  final file = MidiFile(
      format: 0, ppq: 480, tracks: <MidiTrack>[MidiTrack(events: events)]);
  return SongBuilder.build(file);
}

void main() {
  test('velocityPercent：曲内 p10 → 0%，p90 → 100%', () {
    // 11 个音符 p10 = v[1] = 50, p90 = v[9] = 125
    final song = _songWithVelocities(
        <int>[40, 50, 60, 70, 80, 90, 100, 110, 120, 125, 127]);
    final byVel = <int, Note>{
      for (final n in song.notes) n.velocity: n,
    };
    expect(song.velocityPercent(byVel[50]!), 0);
    expect(song.velocityPercent(byVel[125]!), 100);
    expect(song.velocityPercent(byVel[90]!), 53);
    // 超出分位范围 → clamp 到 0 / 100
    expect(song.velocityPercent(byVel[40]!), 0);
    expect(song.velocityPercent(byVel[127]!), 100);
  });

  test('velocityPercent：全曲力度相同 → 回退到 v/127 比例', () {
    final song = _songWithVelocities(<int>[88, 88, 88, 88]);
    for (final n in song.notes) {
      expect(song.velocityPercent(n), (88 / 127 * 100).round());
    }
  });

  test('AppSettings.velocityMode 默认 0（关），JSON 往返保留；旧 showVelocity=true 兼容为数字',
      () {
    expect(const AppSettings().velocityMode, 0);
    const bright = AppSettings(velocityMode: 1);
    expect(bright.toJson()['velocityMode'], 1);
    expect(AppSettings.fromJson(bright.toJson()).velocityMode, 1);
    expect(
        AppSettings.fromJson(const <String, dynamic>{'velocityMode': 2})
            .velocityMode,
        2);
    expect(
        AppSettings.fromJson(const <String, dynamic>{'showVelocity': true})
            .velocityMode,
        2);
  });
}
