import 'package:flutter_test/flutter_test.dart';
import 'package:raseen_one/core/utils/clipboard_text.dart';

void main() {
  group('trimPunctuation', () {
    test('يقصّ علامات الترقيم من الأطراف فقط', () {
      expect(ClipboardText.trimPunctuation('«مرحبا»'), 'مرحبا');
      expect(ClipboardText.trimPunctuation('،مرحبا،'), 'مرحبا');
      expect(ClipboardText.trimPunctuation('(اسم)'), 'اسم');
    });

    test('يُبقي العلامات داخل الكلمة', () {
      expect(ClipboardText.trimPunctuation('1.500'), '1.500');
      expect(ClipboardText.trimPunctuation('ل.س'), 'ل.س');
      expect(ClipboardText.trimPunctuation('0933-123'), '0933-123');
    });

    test('الكلمة كلها ترقيم تصبح فارغة', () {
      expect(ClipboardText.trimPunctuation('«»'), '');
      expect(ClipboardText.trimPunctuation(''), '');
    });
  });

  group('tokenizeLines', () {
    test('يفصل الكلمات ويعيد بنية الأسطر', () {
      expect(
        ClipboardText.tokenizeLines('المبلغ:500\nمحمد،أحمد'),
        [
          ['المبلغ', '500'],
          ['محمد', 'أحمد'],
        ],
      );
    });

    test('لا يكسر الأرقام التي بداخلها فاصلة', () {
      expect(
        ClipboardText.tokenizeLines('المبلغ: 1,500'),
        [
          ['المبلغ', '1,500'],
        ],
      );
    });

    test('يتجاوز الأسطر الفارغة ويجمّع المسافات', () {
      expect(
        ClipboardText.tokenizeLines('\n\nمرحبا   بالعالم\n'),
        [
          ['مرحبا', 'بالعالم'],
        ],
      );
    });
  });

  group('normalizeDigits', () {
    test('يحوّل الأرقام العربية والفارسية إلى لاتينية', () {
      expect(
        ClipboardText.normalizeDigits('٠١٢٣٤٥٦٧٨٩ ۰۱۲۳۴۵۶۷۸۹ 09'),
        '0123456789 0123456789 09',
      );
    });
  });

  group('normalizeArabic', () {
    test('يوحّد الألف والتاء المربوطة والألف المقصورة', () {
      expect(ClipboardText.normalizeArabic('أإآ'), 'ااا');
      expect(ClipboardText.normalizeArabic('ة'), 'ه');
      expect(ClipboardText.normalizeArabic('ى'), 'ي');
    });

    test('يحذف التشكيل والتطويل ويخفض اللاتيني', () {
      expect(ClipboardText.normalizeArabic('مُحَمَّد'), 'محمد');
      expect(ClipboardText.normalizeArabic('مـحـمد'), 'محمد');
      expect(ClipboardText.normalizeArabic('HELLO'), 'hello');
    });
  });

  group('looksNumeric', () {
    test('يُصنّف الكلمات الرقمية', () {
      expect(ClipboardText.looksNumeric('500'), true);
      expect(ClipboardText.looksNumeric('٥٠٠'), true);
      expect(ClipboardText.looksNumeric('hello'), false);
    });
  });

  group('extractNumber', () {
    test('أرقام بسيطة ورموز ملتصقة', () {
      expect(ClipboardText.extractNumber('500'), '500');
      expect(ClipboardText.extractNumber('500\$'), '500');
      expect(ClipboardText.extractNumber('٥٠٠'), '500');
      expect(ClipboardText.extractNumber('المبلغ 12.5 ريال'), '12.5');
      expect(ClipboardText.extractNumber('abc'), isNull);
    });

    test('فواصل الآلاف المحلية', () {
      // «1.500» و«12,500» ثلاثة أرقام بعد الفاصل ⇒ فواصل آلاف
      expect(ClipboardText.extractNumber('1.500'), '1500');
      expect(ClipboardText.extractNumber('12,500'), '12500');
      expect(ClipboardText.extractNumber('1.000.000'), '1000000');
    });

    test('الأجزاء العشرية', () {
      expect(ClipboardText.extractNumber('0.500'), '0.5');
      expect(ClipboardText.extractNumber('1234.500'), '1234.5');
      expect(ClipboardText.extractNumber('2,5'), '2.5');
      expect(ClipboardText.extractNumber('2٫5'), '2.5');
    });

    test('الفاصلان معاً: الأخير عشري', () {
      expect(ClipboardText.extractNumber('1,500.25'), '1500.25');
      expect(ClipboardText.extractNumber('1.500,25'), '1500.25');
    });

    test('الأرقام العربية بفواصل الآلاف', () {
      expect(ClipboardText.extractNumber('المبلغ: ١٬٥٠٠'), '1500');
    });
  });

  group('formatAmount', () {
    test('يُخفي الكسر العشري للقيم الصحيحة', () {
      expect(ClipboardText.formatAmount(1500), '1500');
      expect(ClipboardText.formatAmount(1500.0), '1500');
      expect(ClipboardText.formatAmount(-3.0), '-3');
      expect(ClipboardText.formatAmount(1500.25), '1500.25');
    });
  });

  group('cleanForName', () {
    test('يُبقي العربية واللاتينية والأرقام والمسافات فقط', () {
      expect(ClipboardText.cleanForName('محمد-أحمد! 123'), 'محمد احمد 123');
      expect(ClipboardText.cleanForName('  Ali  '), 'Ali');
    });
  });

  group('detectCurrencyCode', () {
    test('الرموز العالمية', () {
      expect(ClipboardText.detectCurrencyCode(r'$500'), 'USD');
      expect(ClipboardText.detectCurrencyCode('€'), 'EUR');
      expect(ClipboardText.detectCurrencyCode('£'), 'GBP');
    });

    test('الجذور العربية مع السوابق واللواحق', () {
      expect(ClipboardText.detectCurrencyCode('500 دولار'), 'USD');
      expect(ClipboardText.detectCurrencyCode('بالدولار'), 'USD');
      expect(ClipboardText.detectCurrencyCode('100 ل.س'), 'SYP');
      expect(ClipboardText.detectCurrencyCode('ليرة تركية'), 'TRY');
    });

    test('الكلمات المبهمة وحدها لا تُحسم', () {
      expect(ClipboardText.detectCurrencyCode('ليرة'), isNull);
      expect(ClipboardText.detectCurrencyCode('100'), isNull);
    });

    test('أسماء البلدان لا تُحسب عملات', () {
      expect(ClipboardText.detectCurrencyCode('السعودية'), isNull);
      expect(ClipboardText.detectCurrencyCode('تركيا'), isNull);
      expect(ClipboardText.detectCurrencyCode('سوريا'), isNull);
    });

    test('الرموز المعروفة في الصندوق أولوية', () {
      expect(
        ClipboardText.detectCurrencyCode('500 XYZ', knownCodes: ['XYZ']),
        'XYZ',
      );
    });
  });
}
