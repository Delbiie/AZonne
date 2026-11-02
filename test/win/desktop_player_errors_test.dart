import 'package:flixquest/desktop/player/desktop_player.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a missing audio output does not fail the source', () {
    expect(
        isFatalPlayerError(
            'Could not open/initialize audio device -> no sound.'),
        isFalse);
    expect(isFatalPlayerError('Failed to recognize file format.'), isTrue);
    expect(isFatalPlayerError('Loading failed'), isTrue);
  });
}
