// Windows DPAPI (CryptProtectData): encrypts small secrets (the account
// session) for the current Windows user. A copied portable folder on another
// PC/user simply asks to sign in again.
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

const _magic = [0x46, 0x51, 0x44, 0x31]; // "FQD1"

List<int> dpapiProtect(List<int> plain) {
  if (!Platform.isWindows) return plain;
  return using((Arena alloc) {
    final pIn = alloc<Uint8>(plain.isEmpty ? 1 : plain.length);
    pIn.asTypedList(plain.length).setAll(0, plain);
    final inBlob = alloc<CRYPT_INTEGER_BLOB>()
      ..ref.cbData = plain.length
      ..ref.pbData = pIn;
    final outBlob = alloc<CRYPT_INTEGER_BLOB>();
    if (CryptProtectData(
            inBlob, nullptr, nullptr, nullptr, nullptr, 0, outBlob) ==
        0) {
      throw WindowsException(GetLastError());
    }
    try {
      return [
        ..._magic,
        ...Uint8List.fromList(
            outBlob.ref.pbData.asTypedList(outBlob.ref.cbData)),
      ];
    } finally {
      LocalFree(outBlob.ref.pbData);
    }
  });
}

List<int> dpapiUnprotect(List<int> data) {
  if (!Platform.isWindows) return data;
  if (data.length < 4 ||
      data[0] != _magic[0] ||
      data[1] != _magic[1] ||
      data[2] != _magic[2] ||
      data[3] != _magic[3]) {
    return data; // plain (written before encryption was available)
  }
  final body = data.sublist(4);
  return using((Arena alloc) {
    final pIn = alloc<Uint8>(body.isEmpty ? 1 : body.length);
    pIn.asTypedList(body.length).setAll(0, body);
    final inBlob = alloc<CRYPT_INTEGER_BLOB>()
      ..ref.cbData = body.length
      ..ref.pbData = pIn;
    final outBlob = alloc<CRYPT_INTEGER_BLOB>();
    if (CryptUnprotectData(
            inBlob, nullptr, nullptr, nullptr, nullptr, 0, outBlob) ==
        0) {
      throw WindowsException(GetLastError());
    }
    try {
      return Uint8List.fromList(
          outBlob.ref.pbData.asTypedList(outBlob.ref.cbData));
    } finally {
      LocalFree(outBlob.ref.pbData);
    }
  });
}
