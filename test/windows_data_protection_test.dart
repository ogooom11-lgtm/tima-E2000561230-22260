import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:raseen_one/core/services/windows_data_protection.dart';

void main() {
  test('DPAPI round trip preserves binary key', () {
    final key = Uint8List.fromList(List.generate(32, (i) => i));
    final encrypted = WindowsDataProtection.protect(key);
    expect(encrypted, isNot(orderedEquals(key)));
    expect(WindowsDataProtection.unprotect(encrypted), orderedEquals(key));
  }, skip: !Platform.isWindows);

  test('DPAPI rejects modified ciphertext', () {
    final encrypted = WindowsDataProtection.protect(Uint8List.fromList([1, 2, 3]));
    encrypted[encrypted.length ~/ 2] ^= 0xff;
    expect(() => WindowsDataProtection.unprotect(encrypted), throwsStateError);
  }, skip: !Platform.isWindows);

  test('DPAPI rejects empty input', () {
    expect(() => WindowsDataProtection.protect(Uint8List(0)), throwsArgumentError);
  }, skip: !Platform.isWindows);

  test('DPAPI does not fall back to plaintext outside Windows', () {
    expect(() => WindowsDataProtection.protect(Uint8List.fromList([1])), throwsUnsupportedError);
  }, skip: Platform.isWindows);
}
