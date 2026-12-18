import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'package:ffi/ffi.dart';

final class _Blob extends Struct {
  @Uint32()
  external int length;
  external Pointer<Uint8> data;
}

typedef _CryptNative = Int32 Function(Pointer<_Blob>, Pointer<Void>,
    Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _CryptDart = int Function(Pointer<_Blob>, Pointer<Void>,
    Pointer<_Blob>, Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);
typedef _FreeNative = Pointer<Void> Function(Pointer<Void>);
typedef _FreeDart = Pointer<Void> Function(Pointer<Void>);

/// Windows DPAPI, scoped to the current Windows user. No plaintext fallback.
class WindowsDataProtection {
  static Uint8List protect(Uint8List bytes) => _transform(bytes, true);
  static Uint8List unprotect(Uint8List bytes) => _transform(bytes, false);

  static Uint8List _transform(Uint8List bytes, bool encrypt) {
    if (!Platform.isWindows) throw UnsupportedError('Windows DPAPI required');
    if (bytes.isEmpty) throw ArgumentError('Empty DPAPI input');
    final crypt = DynamicLibrary.open('crypt32.dll').lookupFunction<_CryptNative, _CryptDart>(
      encrypt ? 'CryptProtectData' : 'CryptUnprotectData',
    );
    final free = DynamicLibrary.open('kernel32.dll').lookupFunction<_FreeNative, _FreeDart>('LocalFree');
    final input = calloc<_Blob>();
    final output = calloc<_Blob>();
    final buffer = calloc<Uint8>(bytes.length);
    try {
      buffer.asTypedList(bytes.length).setAll(0, bytes);
      input.ref.length = bytes.length;
      input.ref.data = buffer;
      final ok = crypt(input, nullptr, nullptr, nullptr, nullptr, 1, output);
      if (ok == 0 || output.ref.data == nullptr) {
        throw StateError('Windows data protection failed');
      }
      return Uint8List.fromList(output.ref.data.asTypedList(output.ref.length));
    } finally {
      buffer.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
      if (output.ref.data != nullptr) {
        output.ref.data.asTypedList(output.ref.length).fillRange(0, output.ref.length, 0);
        free(output.ref.data.cast<Void>());
      }
      calloc.free(buffer);
      calloc.free(input);
      calloc.free(output);
    }
  }
}
