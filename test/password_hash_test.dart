import 'package:flutter_test/flutter_test.dart';
import 'package:raseen_one/core/utils/password_hash.dart';

void main() {
  test('rejects plaintext and legacy hashes', () {
    expect(PasswordHash.check('secret', 'secret').ok, isFalse);
    expect(PasswordHash.check('secret', 'sha256').ok, isFalse);
  });
  test('rejects malformed password records', () {
    final malformed = ['pbkdf2-sha256-v1', 'bad', 'bad'].join(String.fromCharCode(36));
    expect(PasswordHash.check('secret', malformed).ok, isFalse);
  });
  test('generates distinct random salts', () {
    expect(PasswordHash.newSalt(), isNot(PasswordHash.newSalt()));
  });
  test('verifies correct password and rejects wrong password', () {
    final stored = PasswordHash.encode('a strong test password');
    expect(PasswordHash.isHashed(stored), isTrue);
    expect(PasswordHash.check('a strong test password', stored).ok, isTrue);
    expect(PasswordHash.check('wrong password', stored).ok, isFalse);
  });
}
