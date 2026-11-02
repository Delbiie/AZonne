import 'package:flixquest/desktop/player/desktop_language.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('audio track detail from mpv codec/channels', () {
    expect(audioTrackDetail(codec: 'ac3', channels: 'unknown6'),
        ' · Dolby Digital 5.1');
    expect(audioTrackDetail(codec: 'eac3', channels: '5.1(side)'),
        ' · Dolby Digital Plus 5.1');
    expect(
        audioTrackDetail(codec: 'aac', channels: 'unknown2'), ' · AAC Stereo');
    expect(audioTrackDetail(codec: 'dts', channelCount: 8), ' · DTS 7.1');
    expect(audioTrackDetail(codec: 'pcm_s16le', channels: 'stereo'),
        ' · PCM Stereo');
    expect(audioTrackDetail(), '');
  });
}
