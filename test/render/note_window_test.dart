import 'package:flutter_test/flutter_test.dart';
import 'package:midi_waterfall/render/note_window.dart';

import '../core/helpers.dart';

void main() {
  test('activeKeysAt / activeNotesAt', () {
    final song = buildSong(<List<int>>[
      <int>[60, 0, 480],
      <int>[64, 240, 720],
      <int>[67, 480, 960],
    ]);
    expect(activeKeysAt(song, 300), <int>{60, 64});
    expect(activeNotesAt(song, 300).length, 2);
    expect(activeKeysAt(song, 480), <int>{64, 67});
    expect(activeKeysAt(song, 0), <int>{60});
    expect(activeKeysAt(song, -1), isEmpty);
    expect(activeKeysAt(song, 1000), isEmpty);
  });

  test('visibleNotes 窗口过滤', () {
    final song = buildSong(<List<int>>[
      <int>[60, 0, 480],
      <int>[64, 240, 720],
      <int>[67, 480, 960],
    ]);
    final all = visibleNotes(song, 300, 480); // tickOn <= 780
    expect(all.map((n) => n.key).toList(), <int>[60, 64, 67]);

    final near = visibleNotes(song, 300, 100); // tickOn <= 400
    expect(near.map((n) => n.key).toList(), <int>[60, 64]);

    final past = visibleNotes(song, 2000, 480);
    expect(past, isEmpty);
  });
}
