/// 编辑命令（Command 模式）：移动、缩放、手/指分配，支持撤销/重做。
library;

import 'song.dart';

/// 编辑命令基类。所有对 [Note] 的修改必须经由命令执行，以便撤销。
abstract class EditCommand {
  void apply();

  void undo();

  String get label;
}

/// 移动音符（时间 + 音高）。构造时校验范围。
class MoveNoteCommand implements EditCommand {
  MoveNoteCommand(this.note, this.deltaTick, this.deltaKey) {
    if (note.key + deltaKey < 0 || note.key + deltaKey > 127) {
      throw ArgumentError('目标音高超出 MIDI 范围 (0..127)');
    }
    if (note.tickOn + deltaTick < 0) {
      throw ArgumentError('目标时间早于乐曲起点');
    }
  }

  final Note note;
  final int deltaTick;
  final int deltaKey;

  @override
  String get label => '移动音符';

  @override
  void apply() {
    note.tickOn += deltaTick;
    note.tickOff += deltaTick;
    note.key += deltaKey;
  }

  @override
  void undo() {
    note.tickOn -= deltaTick;
    note.tickOff -= deltaTick;
    note.key -= deltaKey;
  }
}

/// 调整音符时值（仅改 tickOff）。时值至少 1 tick。
class ResizeNoteCommand implements EditCommand {
  ResizeNoteCommand(this.note, this.newTickOff) : oldTickOff = note.tickOff {
    if (newTickOff < note.tickOn + 1) {
      throw ArgumentError('时值必须至少为 1 tick');
    }
  }

  final Note note;
  final int oldTickOff;
  final int newTickOff;

  @override
  String get label => '调整时值';

  @override
  void apply() {
    note.tickOff = newTickOff;
  }

  @override
  void undo() {
    note.tickOff = oldTickOff;
  }
}

/// 修改音符的左右手与手指分配。
class AssignHandFingerCommand implements EditCommand {
  AssignHandFingerCommand(this.note, this.newHand, this.newFinger)
      : oldHand = note.hand,
        oldFinger = note.finger {
    final f = newFinger;
    if (f != null && (f < 1 || f > 5)) {
      throw ArgumentError('手指编号必须为 1..5');
    }
  }

  final Note note;
  final Hand? oldHand;
  final int? oldFinger;
  final Hand? newHand;
  final int? newFinger;

  @override
  String get label => '手/指分配';

  @override
  void apply() {
    note.hand = newHand;
    note.finger = newFinger;
  }

  @override
  void undo() {
    note.hand = oldHand;
    note.finger = oldFinger;
  }
}

/// 切换音符所属轨道（只允许 0 / 1 两个轨道，对应 Q / E 两种颜色）。
class AssignTrackCommand implements EditCommand {
  AssignTrackCommand(this.note, this.newTrack) : oldTrack = note.track {
    if (newTrack != 0 && newTrack != 1) {
      throw ArgumentError('轨道只能是 0 或 1');
    }
  }

  final Note note;
  final int oldTrack;
  final int newTrack;

  @override
  String get label => '切换轨道';

  @override
  void apply() {
    note.track = newTrack;
  }

  @override
  void undo() {
    note.track = oldTrack;
  }
}

/// 修改音符力度（0..127 的绝对 MIDI 值，不是归一化百分比）。
class SetVelocityCommand implements EditCommand {
  SetVelocityCommand(this.note, this.newVelocity)
      : oldVelocity = note.velocity {
    if (newVelocity < 0 || newVelocity > 127) {
      throw ArgumentError('力度必须在 0..127 之间');
    }
  }

  final Note note;
  final int oldVelocity;
  final int newVelocity;

  @override
  String get label => '修改力度';

  @override
  void apply() {
    note.velocity = newVelocity;
  }

  @override
  void undo() {
    note.velocity = oldVelocity;
  }
}

/// 添加音符（C 键）：插入到 song.notes（保持按 tickOn 排序），撤销时移除。
class AddNoteCommand implements EditCommand {
  AddNoteCommand(this.song, this.note);

  final Song song;
  final Note note;

  @override
  String get label => '添加音符';

  @override
  void apply() {
    var i = 0;
    while (i < song.notes.length &&
        (song.notes[i].tickOn < note.tickOn ||
            (song.notes[i].tickOn == note.tickOn &&
                song.notes[i].id < note.id))) {
      i++;
    }
    song.notes.insert(i, note);
  }

  @override
  void undo() {
    song.notes.remove(note);
  }
}

/// 删除音符（Delete 键）：撤销时放回原位置。
class DeleteNoteCommand implements EditCommand {
  DeleteNoteCommand(this.song, this.note);

  final Song song;
  final Note note;
  int _index = -1;

  @override
  String get label => '删除音符';

  @override
  void apply() {
    _index = song.notes.indexOf(note);
    if (_index >= 0) song.notes.removeAt(_index);
  }

  @override
  void undo() {
    if (_index >= 0 && _index <= song.notes.length) {
      song.notes.insert(_index, note);
    } else {
      song.notes.add(note);
    }
  }
}

/// 撤销/重做栈。
/// 复合命令（批量编辑）：把多个子命令当作一步执行 / 撤销。
class CompositeCommand implements EditCommand {
  CompositeCommand(this.commands, {this.label = '批量编辑'});

  final List<EditCommand> commands;

  @override
  final String label;

  @override
  void apply() {
    for (final c in commands) {
      c.apply();
    }
  }

  @override
  void undo() {
    for (final c in commands.reversed) {
      c.undo();
    }
  }
}

class CommandHistory {
  final List<EditCommand> _undo = <EditCommand>[];
  final List<EditCommand> _redo = <EditCommand>[];

  bool get canUndo => _undo.isNotEmpty;

  bool get canRedo => _redo.isNotEmpty;

  void execute(EditCommand command) {
    command.apply();
    _undo.add(command);
    _redo.clear();
  }

  bool undo() {
    if (_undo.isEmpty) return false;
    final c = _undo.removeLast();
    c.undo();
    _redo.add(c);
    return true;
  }

  bool redo() {
    if (_redo.isEmpty) return false;
    final c = _redo.removeLast();
    c.apply();
    _undo.add(c);
    return true;
  }
}

/// 歌曲文档：模型 + 命令栈 + 变更通知（UI 订阅以触发重绘/重排程）。
class SongDocument {
  SongDocument(this.song);

  final Song song;
  final CommandHistory history = CommandHistory();
  final List<void Function()> _listeners = <void Function()>[];
  bool _dirty = false;

  /// 自上次 markClean 后是否发生过编辑。
  bool get dirty => _dirty;

  void addListener(void Function() listener) => _listeners.add(listener);

  void removeListener(void Function() listener) => _listeners.remove(listener);

  /// 执行命令并通知。
  void apply(EditCommand command) {
    history.execute(command);
    _dirty = true;
    _notify();
  }

  bool undo() {
    final ok = history.undo();
    if (ok) {
      _dirty = true;
      _notify();
    }
    return ok;
  }

  bool redo() {
    final ok = history.redo();
    if (ok) {
      _dirty = true;
      _notify();
    }
    return ok;
  }

  void markClean() {
    _dirty = false;
    _notify();
  }

  void _notify() {
    song.invalidateTimingCache();
    for (final l in List.of(_listeners)) {
      l();
    }
  }
}
