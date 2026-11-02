import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flixquest/desktop/drop_intake.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _bstr(String s) {
  final b = utf8.encode(s);
  return Uint8List.fromList(<int>[...ascii.encode('${b.length}:'), ...b]);
}

void main() {
  const hex = 'c9e15763f722f23e98a29decdfae341b98d53056';

  test('magnet links: hex and base32 hashes, title from dn', () {
    final m = magnetIn('  magnet:?xt=urn:btih:$hex&dn=Big+Buck+Bunny  ')!;
    expect(infoHashOf(m), hex);
    expect(magnetTitle(m), 'Big Buck Bunny');
    // Base32 of the same 20 bytes.
    const b32 = 'ZHQVOY7XELZD5GFCTXWN7LRUDOMNKMCW';
    expect(infoHashOf('magnet:?xt=urn:btih:$b32'), hex);
    expect(magnetIn('no link here'), isNull);
    expect(magnetIn('magnet:?xt=urn:btih:short'), isNull);
  });

  test('a .torrent file becomes a magnet with its info hash and trackers',
      () async {
    final info = <int>[
      ...ascii.encode('d'),
      ..._bstr('length'),
      ...ascii.encode('i1024e'),
      ..._bstr('name'),
      ..._bstr('Sintel.mkv'),
      ..._bstr('piece length'),
      ...ascii.encode('i16384e'),
      ..._bstr('pieces'),
      ..._bstr('x' * 20),
      ...ascii.encode('e'),
    ];
    final torrent = Uint8List.fromList(<int>[
      ...ascii.encode('d'),
      ..._bstr('announce'),
      ..._bstr('udp://tracker.example:1337'),
      ..._bstr('info'),
      ...info,
      ...ascii.encode('e'),
    ]);
    final magnet = magnetFromTorrent(torrent)!;
    expect(infoHashOf(magnet), sha1.convert(info).toString());
    expect(magnetTitle(magnet), 'Sintel.mkv');
    expect(magnet, contains('tr=udp%3A%2F%2Ftracker.example%3A1337'));

    final dir = await Directory.systemTemp.createTemp('fq_drop');
    final f = File('${dir.path}/a.torrent')..writeAsBytesSync(torrent);
    final v = File('${dir.path}/My Film.mkv')..writeAsBytesSync(<int>[0]);
    final other = File('${dir.path}/notes.pdf')..writeAsBytesSync(<int>[0]);
    final t = await intakeFromPaths(<String>[f.path]);
    expect(t!.kind, IntakeKind.magnet);
    final video = await intakeFromPaths(<String>[other.path, v.path]);
    expect(video!.kind, IntakeKind.video);
    expect(video.title, 'My Film');
    expect(await intakeFromPaths(<String>[other.path]), isNull);
    expect(
        magnetFromTorrent(Uint8List.fromList(utf8.encode('garbage'))), isNull);
    await dir.delete(recursive: true);
  });
}
