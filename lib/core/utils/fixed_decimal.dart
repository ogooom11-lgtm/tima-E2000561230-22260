/// Exact decimal arithmetic. No binary floating point conversion.
class FixedDecimal {
  final BigInt units;
  final int scale;
  FixedDecimal(this.units, this.scale) {
    if (scale < 0 || scale > 18) throw ArgumentError.value(scale);
  }

  static BigInt _pow(int n) => BigInt.from(10).pow(n);

  factory FixedDecimal.parse(String text, {required int scale}) {
    if (scale < 0 || scale > 18) throw ArgumentError.value(scale);
    final match = RegExp(r'^([+-]?)([0-9]+)(?:\.([0-9]+))?$').firstMatch(text.trim());
    if (match == null) throw FormatException('Invalid decimal', text);
    final fraction = match.group(3) ?? '';
    if (fraction.length > scale) throw FormatException('Excess decimal precision', text);
    final magnitude = BigInt.parse(match.group(2)!) * _pow(scale) +
        BigInt.parse(fraction.padRight(scale, '0').isEmpty ? '0' : fraction.padRight(scale, '0'));
    return FixedDecimal(match.group(1) == '-' ? -magnitude : magnitude, scale);
  }

  FixedDecimal operator +(FixedDecimal other) {
    if (scale != other.scale) throw ArgumentError('Scale mismatch');
    return FixedDecimal(units + other.units, scale);
  }

  FixedDecimal operator -(FixedDecimal other) {
    if (scale != other.scale) throw ArgumentError('Scale mismatch');
    return FixedDecimal(units - other.units, scale);
  }

  static BigInt _round(BigInt numerator, BigInt denominator) {
    if (denominator == BigInt.zero) throw ArgumentError('Division by zero');
    final negative = numerator.isNegative != denominator.isNegative;
    final n = numerator.abs(), d = denominator.abs();
    var q = n ~/ d;
    if ((n % d) * BigInt.two >= d) q += BigInt.one;
    return negative ? -q : q;
  }

  FixedDecimal multiply(FixedDecimal other, {required int resultScale}) {
    if (resultScale < 0 || resultScale > 18) throw ArgumentError.value(resultScale);
    return FixedDecimal(_round(units * other.units * _pow(resultScale), _pow(scale + other.scale)), resultScale);
  }

  FixedDecimal divide(FixedDecimal other, {required int resultScale}) {
    if (resultScale < 0 || resultScale > 18) throw ArgumentError.value(resultScale);
    return FixedDecimal(_round(units * _pow(other.scale + resultScale), other.units * _pow(scale)), resultScale);
  }

  @override
  String toString() {
    final digits = units.abs().toString().padLeft(scale + 1, '0');
    final sign = units.isNegative ? '-' : '';
    if (scale == 0) return '$sign$digits';
    return '$sign${digits.substring(0, digits.length - scale)}.${digits.substring(digits.length - scale)}';
  }
}
