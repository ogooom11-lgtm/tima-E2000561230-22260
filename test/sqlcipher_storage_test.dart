import 'dart:io';
import 'dart:math';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:raseen_one/core/storage/sqlcipher_windows.dart';

void main() {
  test('SQLCipher persists encrypted records and rejects wrong keys', () async {
    SqlCipherWindows.initialize();
    final dir = await Directory.systemTemp.createTemp('finaxis_cipher_');
    final file = File('${dir.path}/test.sqlite');
    final random = Random.secure();
    final key = List<int>.generate(32, (_) => random.nextInt(256));
    final wrongKey = List<int>.of(key);
    wrongKey[0] ^= 1;
    try {
      final db = sqlite3.open(file.path);
      try {
        SqlCipherWindows.configure(db, key);
        db.execute('CREATE TABLE records (amount INTEGER NOT NULL)');
        db.execute('INSERT INTO records VALUES (12550)');
      } finally {
        db.dispose();
      }
      final bytes = await file.readAsBytes();
      expect(bytes.length, greaterThan(16));
      expect(String.fromCharCodes(bytes.take(16)), isNot('SQLite format 3\u0000'));
      final wrong = sqlite3.open(file.path);
      try {
        expect(() => SqlCipherWindows.configure(wrong, wrongKey), throwsA(anything));
      } finally {
        wrong.dispose();
      }
      final restored = sqlite3.open(file.path);
      try {
        SqlCipherWindows.configure(restored, key);
        expect(restored.select('SELECT amount FROM records').single['amount'], 12550);
        expect(restored.select('PRAGMA integrity_check').single.values.single, 'ok');
      } finally {
        restored.dispose();
      }
    } finally {
      await dir.delete(recursive: true);
    }
  }, skip: !Platform.isWindows);
}
