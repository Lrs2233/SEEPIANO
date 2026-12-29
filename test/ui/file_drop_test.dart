import 'package:flutter_test/flutter_test.dart';
import 'package:midi_waterfall/ui/file_browser.dart';

void main() {
  test('dropPathAccepted：按扩展名接受（不区分大小写）', () {
    const midi = <String>['mid', 'midi'];
    expect(dropPathAccepted(r'D:\x\a.mid', midi), isTrue);
    expect(dropPathAccepted(r'D:\x\a.MIDI', midi), isTrue);
    expect(dropPathAccepted(r'D:\x\a.sf2', midi), isFalse);
    expect(dropPathAccepted(r'D:\x\a.wav', midi), isFalse);
    expect(dropPathAccepted(r'D:\x\a.midi.bak', midi), isFalse);

    const sf2 = <String>['sf2'];
    expect(dropPathAccepted(r'D:\x\a.SF2', sf2), isTrue);
    expect(dropPathAccepted(r'D:\x\a.mid', sf2), isFalse);
  });
}
