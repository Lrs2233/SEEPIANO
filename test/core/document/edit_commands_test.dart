import 'package:midi_waterfall/core/document/edit_commands.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:test/test.dart';

import '../helpers.dart';

void main() {
  group('MoveNoteCommand', () {
    test('apply / undo / redo', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480],
      ]);
      final note = song.notes.first;
      final cmd = MoveNoteCommand(note, 240, 2);

      cmd.apply();
      expect(note.tickOn, 240);
      expect(note.tickOff, 720);
      expect(note.key, 62);

      cmd.undo();
      expect(note.tickOn, 0);
      expect(note.tickOff, 480);
      expect(note.key, 60);

      cmd.apply();
      expect(note.key, 62);
    });

    test('越界移动被拒绝', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480],
      ]);
      final note = song.notes.first;
      expect(() => MoveNoteCommand(note, -1, 0), throwsArgumentError);
      expect(() => MoveNoteCommand(note, 0, 100), throwsArgumentError);
    });
  });

  group('ResizeNoteCommand', () {
    test('时值至少 1 tick', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480],
      ]);
      final note = song.notes.first;
      expect(() => ResizeNoteCommand(note, 0), throwsArgumentError);

      final cmd = ResizeNoteCommand(note, 240);
      cmd.apply();
      expect(note.tickOff, 240);
      cmd.undo();
      expect(note.tickOff, 480);
    });
  });

  group('AssignHandFingerCommand', () {
    test('apply / undo / redo', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480],
      ]);
      final note = song.notes.first;
      final cmd = AssignHandFingerCommand(note, Hand.left, 3);

      cmd.apply();
      expect(note.hand, Hand.left);
      expect(note.finger, 3);

      cmd.undo();
      expect(note.hand, isNull);
      expect(note.finger, isNull);

      cmd.apply();
      expect(note.finger, 3);
    });

    test('手指编号校验', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480],
      ]);
      expect(() => AssignHandFingerCommand(song.notes.first, Hand.right, 6),
          throwsArgumentError);
      expect(() => AssignHandFingerCommand(song.notes.first, Hand.right, 0),
          throwsArgumentError);
    });
  });

  group('CommandHistory / SongDocument', () {
    test('undo 后执行新命令清空 redo 栈', () {
      final doc = SongDocument(buildSong(<List<int>>[
        <int>[60, 0, 480],
      ]));
      final note = doc.song.notes.first;
      doc.apply(MoveNoteCommand(note, 1, 0));
      doc.apply(MoveNoteCommand(note, 1, 0));
      expect(doc.undo(), isTrue);
      expect(doc.history.canRedo, isTrue);

      doc.apply(MoveNoteCommand(note, 2, 0));
      expect(doc.history.canRedo, isFalse);
      expect(note.tickOn, 3);
    });

    test('undo/redo 到栈空为止', () {
      final doc = SongDocument(buildSong(<List<int>>[
        <int>[60, 0, 480],
      ]));
      expect(doc.undo(), isFalse);
      expect(doc.redo(), isFalse);
    });

    test('dirty 标记与监听通知', () {
      final doc = SongDocument(buildSong(<List<int>>[
        <int>[60, 0, 480],
      ]));
      var notified = 0;
      doc.addListener(() => notified++);

      expect(doc.dirty, isFalse);
      doc.apply(MoveNoteCommand(doc.song.notes.first, 1, 0));
      expect(doc.dirty, isTrue);
      expect(notified, 1);

      doc.markClean();
      expect(doc.dirty, isFalse);
      expect(notified, 2);
    });
  });

  group('AddNoteCommand / DeleteNoteCommand', () {
    Note newNote(int id, int tickOn, int tickOff) => Note(
          id: id,
          track: 0,
          channel: 0,
          key: 60,
          tickOn: tickOn,
          tickOff: tickOff,
          velocity: 100,
        );

    test('添加音符：插入有序位置，撤销移除，重做再插入', () {
      final doc = SongDocument(buildSong(<List<int>>[
        <int>[60, 0, 480],
        <int>[64, 960, 1440],
      ]));
      final note = newNote(99, 480, 960);
      doc.apply(AddNoteCommand(doc.song, note));
      expect(doc.song.notes.length, 3);
      expect(doc.song.notes[1].id, 99);
      doc.undo();
      expect(doc.song.notes.length, 2);
      doc.redo();
      expect(doc.song.notes.length, 3);
      expect(doc.song.notes[1].id, 99);
    });

    test('删除音符：撤销放回原位置', () {
      final doc = SongDocument(buildSong(<List<int>>[
        <int>[60, 0, 480],
        <int>[64, 960, 1440],
      ]));
      final note = doc.song.notes[1];
      doc.apply(DeleteNoteCommand(doc.song, note));
      expect(doc.song.notes.length, 1);
      doc.undo();
      expect(doc.song.notes.length, 2);
      expect(doc.song.notes[1].id, note.id);
      doc.redo();
      expect(doc.song.notes.length, 1);
    });
  });

  group('AssignTrackCommand', () {
    test('仅允许 0 / 1，可撤销', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480],
      ]);
      final note = song.notes.first;
      final cmd = AssignTrackCommand(note, 1);
      cmd.apply();
      expect(note.track, 1);
      cmd.undo();
      expect(note.track, 0);
      expect(() => AssignTrackCommand(note, 2), throwsArgumentError);
    });
  });

  group('CompositeCommand（框选批量编辑）', () {
    test('批量改轨道：一次 undo 全部还原', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480],
        <int>[64, 240, 720],
        <int>[67, 480, 960],
      ]);
      final doc = SongDocument(song);
      final cmd = CompositeCommand(<EditCommand>[
        for (final n in song.notes.where((n) => n.tickOn > 0))
          AssignTrackCommand(n, 1),
      ]);
      doc.apply(cmd);
      expect(song.notes.where((n) => n.track == 1).length, 2);
      doc.undo();
      expect(song.notes.every((n) => n.track == 0), true);
      doc.redo();
      expect(song.notes.where((n) => n.track == 1).length, 2);
    });

    test('批量删除：一次 undo 全部还回来', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480],
        <int>[64, 240, 720],
        <int>[67, 480, 960],
      ]);
      final doc = SongDocument(song);
      final notes = song.notes.toList();
      final cmd = CompositeCommand(
          <EditCommand>[for (final n in notes) DeleteNoteCommand(song, n)]);
      doc.apply(cmd);
      expect(song.notes, isEmpty);
      doc.undo();
      expect(song.notes.length, 3);
      expect(song.notes.map((n) => n.key).toList(), <int>[60, 64, 67]);
    });
  });

  group('SetVelocityCommand', () {
    test('apply / undo 修改绝对力度（0..127）', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480, 100],
      ]);
      final note = song.notes.first;
      expect(note.velocity, 100);
      final cmd = SetVelocityCommand(note, 64);
      cmd.apply();
      expect(note.velocity, 64);
      cmd.undo();
      expect(note.velocity, 100);
    });

    test('越界力度被拒绝，0 和 127 合法', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480, 100],
      ]);
      final note = song.notes.first;
      expect(() => SetVelocityCommand(note, -1), throwsArgumentError);
      expect(() => SetVelocityCommand(note, 128), throwsArgumentError);
      expect(() => SetVelocityCommand(note, 0), returnsNormally);
      expect(() => SetVelocityCommand(note, 127), returnsNormally);
    });
  });
}
