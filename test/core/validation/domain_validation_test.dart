import 'package:flutter_test/flutter_test.dart';
import 'package:my_look_planner/core/validation/domain_validation.dart';
import 'package:my_look_planner/data/database/database_schema.dart';

void main() {
  // --------------------------------------------------
  // Domain limits
  // --------------------------------------------------

  group('Domain limits', () {
    test('DVT-01 - Production limits remain consistent', () {
      expect(DomainValidation.maxNameLength, 40);
      expect(DomainValidation.maxNoteLength, 320);
      expect(DomainValidation.maxCurrencyLength, 12);

      expect(DomainValidation.minMonetaryValue, 0);
      expect(DomainValidation.maxMonetaryValue, 999999999999);

      expect(DomainValidation.minRating, 0);
      expect(DomainValidation.maxRating, 5);

      expect(
        DatabaseSchema.maxMonetaryValue,
        DomainValidation.maxMonetaryValue,
      );

      expect(DatabaseSchema.monetaryScale, 1000);
      expect(DatabaseSchema.version, 1);
    });
  });

  // --------------------------------------------------
  // Name validation
  // --------------------------------------------------

  group('Name validation', () {
    test('DVT-02 - Accept valid nonblank names', () {
      for (final value in [
        'A',
        'Blue Shirt',
        'Áo sơ mi',
        'お気に入り',
        '我的衣服',
        '좋아하는 옷',
        '👕',
      ]) {
        expect(DomainValidation.isValidName(value), isTrue, reason: value);
      }
    });

    test('DVT-03 - Reject empty and whitespace-only names', () {
      for (final value in ['', ' ', '   ', '\t', '\n', '\r\n']) {
        expect(DomainValidation.isValidName(value), isFalse);
      }
    });

    test('DVT-04 - Enforce ASCII name length boundaries', () {
      expect(DomainValidation.isValidName('a' * 39), isTrue);
      expect(DomainValidation.isValidName('a' * 40), isTrue);
      expect(DomainValidation.isValidName('a' * 41), isFalse);
    });

    test('DVT-05 - Enforce grapheme-safe name boundaries', () {
      for (final grapheme in [
        '👕',
        '❤️',
        '👩‍💻',
        '🇻🇳',
        '👨‍👩‍👧‍👦',
        'a\u0301',
      ]) {
        expect(
          DomainValidation.isValidName(grapheme * 40),
          isTrue,
          reason: grapheme,
        );

        expect(
          DomainValidation.isValidName(grapheme * 41),
          isFalse,
          reason: grapheme,
        );
      }
    });

    test('DVT-06 - Count surrounding whitespace in length', () {
      expect(DomainValidation.isValidName(' Blue Shirt '), isTrue);

      expect(DomainValidation.isValidName(' ${'a' * 38} '), isTrue);

      expect(DomainValidation.isValidName(' ${'a' * 39} '), isFalse);
    });
  });

  // --------------------------------------------------
  // Note validation
  // --------------------------------------------------

  group('Note validation', () {
    test('DVT-07 - Accept null, empty and whitespace notes', () {
      for (final value in <String?>[null, '', ' ', '   ', '\n', '\t']) {
        expect(DomainValidation.isValidNote(value), isTrue);
      }
    });

    test('DVT-08 - Enforce ASCII note length boundaries', () {
      expect(DomainValidation.isValidNote('a' * 319), isTrue);
      expect(DomainValidation.isValidNote('a' * 320), isTrue);
      expect(DomainValidation.isValidNote('a' * 321), isFalse);
    });

    test('DVT-09 - Enforce grapheme-safe note boundaries', () {
      for (final grapheme in [
        '👩‍💻',
        '🇻🇳',
        '❤️',
        '👨‍👩‍👧‍👦',
        'a\u0301',
      ]) {
        expect(DomainValidation.isValidNote(grapheme * 320), isTrue);

        expect(DomainValidation.isValidNote(grapheme * 321), isFalse);
      }
    });

    test('DVT-10 - Accept multilingual and multiline notes', () {
      const value = 'Áo mới 👕\nお気に入り\n我的衣服\n좋아하는 옷';

      expect(DomainValidation.isValidNote(value), isTrue);
      expect(() => DomainValidation.validateNote(value), returnsNormally);
    });
  });

  // --------------------------------------------------
  // Currency validation
  // --------------------------------------------------

  group('Currency validation', () {
    test('DVT-11 - Accept null currency', () {
      expect(DomainValidation.isValidCurrency(null), isTrue);
    });

    test('DVT-12 - Accept standard and custom currencies', () {
      for (final value in [
        'VND',
        'USD',
        'EUR',
        'JPY',
        'vnd',
        '₫',
        '€',
        'Custom',
        ' US Dollar ',
      ]) {
        expect(DomainValidation.isValidCurrency(value), isTrue, reason: value);
      }
    });

    test('DVT-13 - Reject blank currencies', () {
      for (final value in ['', ' ', '   ', '\t', '\n']) {
        expect(DomainValidation.isValidCurrency(value), isFalse);
      }
    });

    test('DVT-14 - Enforce ASCII currency length boundaries', () {
      expect(DomainValidation.isValidCurrency('a' * 11), isTrue);
      expect(DomainValidation.isValidCurrency('a' * 12), isTrue);
      expect(DomainValidation.isValidCurrency('a' * 13), isFalse);
    });

    test('DVT-15 - Enforce grapheme-safe currency boundaries', () {
      for (final grapheme in ['🇻🇳', '❤️', 'a\u0301']) {
        expect(DomainValidation.isValidCurrency(grapheme * 12), isTrue);

        expect(DomainValidation.isValidCurrency(grapheme * 13), isFalse);
      }
    });
  });

  // --------------------------------------------------
  // Calendar date validation
  // --------------------------------------------------

  group('Calendar date validation', () {
    test('DVT-16 - Accept valid calendar dates', () {
      for (final value in [
        '2026-01-01',
        '2026-02-28',
        '2026-04-30',
        '2026-06-30',
        '2026-09-30',
        '2026-11-30',
        '2026-12-31',
      ]) {
        expect(
          DomainValidation.isValidCalendarDate(value),
          isTrue,
          reason: value,
        );
      }
    });

    test('DVT-17 - Accept valid leap-year dates', () {
      for (final value in [
        '2024-02-29',
        '2028-02-29',
        '1600-02-29',
        '2000-02-29',
        '2400-02-29',
      ]) {
        expect(
          DomainValidation.isValidCalendarDate(value),
          isTrue,
          reason: value,
        );
      }
    });

    test('DVT-18 - Reject invalid leap-year dates', () {
      for (final value in [
        '2026-02-29',
        '1900-02-29',
        '2100-02-29',
        '2200-02-29',
        '2300-02-29',
      ]) {
        expect(
          DomainValidation.isValidCalendarDate(value),
          isFalse,
          reason: value,
        );
      }
    });

    test('DVT-19 - Reject impossible calendar days', () {
      for (final value in [
        '2026-01-32',
        '2026-02-30',
        '2028-02-30',
        '2026-04-31',
        '2026-06-31',
        '2026-09-31',
        '2026-11-31',
        '2026-12-00',
      ]) {
        expect(
          DomainValidation.isValidCalendarDate(value),
          isFalse,
          reason: value,
        );
      }
    });

    test('DVT-20 - Reject invalid month values', () {
      for (final value in ['2026-00-01', '2026-13-01', '2026-99-01']) {
        expect(DomainValidation.isValidCalendarDate(value), isFalse);
      }
    });

    test('DVT-21 - Enforce strict date format', () {
      for (final value in [
        '',
        '2026',
        '2026-12',
        '2026-2-01',
        '2026-02-1',
        '26-02-01',
        '20261231',
        '31-12-2026',
        '2026/12/31',
        '2026-12-31T10:00:00',
        '2026-12-31Z',
        ' 2026-12-31',
        '2026-12-31 ',
        '2026-12-31\n',
        'abcd-ef-gh',
        '２０２６-１２-３１',
      ]) {
        expect(
          DomainValidation.isValidCalendarDate(value),
          isFalse,
          reason: value,
        );
      }
    });

    test('DVT-22 - Enforce supported year boundaries', () {
      for (final value in ['0001-01-01', '0004-02-29', '9999-12-31']) {
        expect(DomainValidation.isValidCalendarDate(value), isTrue);
      }

      for (final value in ['0000-01-01', '-001-01-01', '10000-01-01']) {
        expect(DomainValidation.isValidCalendarDate(value), isFalse);
      }
    });
  });

  // --------------------------------------------------
  // Numeric validation
  // --------------------------------------------------

  group('Numeric validation', () {
    test('DVT-23 - Require positive entity IDs', () {
      for (final value in [1, 2, 100, 9223372036854775807]) {
        expect(DomainValidation.isValidEntityId(value), isTrue);
      }

      for (final value in [0, -1, -100]) {
        expect(DomainValidation.isValidEntityId(value), isFalse);
      }
    });

    test('DVT-24 - Enforce rating boundaries', () {
      for (var rating = 0; rating <= 5; rating++) {
        expect(DomainValidation.isValidRating(rating), isTrue);
      }

      for (final value in [-100, -1, 6, 100]) {
        expect(DomainValidation.isValidRating(value), isFalse);
      }
    });

    test('DVT-25 - Accept valid monetary values', () {
      for (final value in <int?>[
        null,
        0,
        1,
        1000,
        999999999998,
        999999999999,
      ]) {
        expect(DomainValidation.isValidMonetaryValue(value), isTrue);
      }
    });

    test('DVT-26 - Reject out-of-range monetary values', () {
      for (final value in [-100, -1, 1000000000000, 9223372036854775807]) {
        expect(DomainValidation.isValidMonetaryValue(value), isFalse);
      }
    });
  });

  // --------------------------------------------------
  // Cross-field monetary validation
  // --------------------------------------------------

  group('Cross-field monetary validation', () {
    test('DVT-27 - Accept absent monetary values', () {
      expect(DomainValidation.isValidMonetary(null, null), isTrue);

      expect(DomainValidation.isValidMonetary(null, 'VND'), isTrue);
    });

    test('DVT-28 - Accept valid value and currency combinations', () {
      for (final value in [0, 1, 1000, 999999999999]) {
        for (final currency in ['VND', 'USD', '₫', 'Custom']) {
          expect(DomainValidation.isValidMonetary(value, currency), isTrue);
        }
      }
    });

    test('DVT-29 - Require currency when value is provided', () {
      for (final value in [0, 1, 1000, 999999999999]) {
        expect(DomainValidation.isValidMonetary(value, null), isFalse);
      }
    });

    test('DVT-30 - Reject invalid monetary combinations', () {
      for (final currency in ['', ' ', '\t', 'a' * 13]) {
        for (final value in <int?>[null, 0, 1000]) {
          expect(DomainValidation.isValidMonetary(value, currency), isFalse);
        }
      }

      for (final value in [-1, 1000000000000]) {
        expect(DomainValidation.isValidMonetary(value, 'VND'), isFalse);
      }
    });
  });

  // --------------------------------------------------
  // Validation API consistency
  // --------------------------------------------------

  group('Validation API consistency', () {
    test('DVT-31 - Throwing APIs accept valid inputs', () {
      void verify<T>(
        List<T> values,
        bool Function(T) isValid,
        void Function(T) validate,
      ) {
        for (final value in values) {
          expect(isValid(value), isTrue);

          expect(() => validate(value), returnsNormally, reason: '$value');
        }
      }

      verify<String>(
        ['Blue Shirt', '👩‍💻' * 40],
        DomainValidation.isValidName,
        DomainValidation.validateName,
      );

      verify<String?>(
        [null, '', 'a' * 320],
        DomainValidation.isValidNote,
        DomainValidation.validateNote,
      );

      verify<String?>(
        [null, 'VND', 'a' * 12],
        DomainValidation.isValidCurrency,
        DomainValidation.validateCurrency,
      );

      verify<String>(
        ['0001-01-01', '2028-02-29', '9999-12-31'],
        DomainValidation.isValidCalendarDate,
        DomainValidation.validateCalendarDate,
      );

      verify<int>(
        [1, 100],
        DomainValidation.isValidEntityId,
        DomainValidation.validateEntityId,
      );

      verify<int>(
        [0, 1, 5],
        DomainValidation.isValidRating,
        DomainValidation.validateRating,
      );

      verify<int?>(
        [null, 0, 1, 999999999999],
        DomainValidation.isValidMonetaryValue,
        DomainValidation.validateMonetaryValue,
      );

      for (final value in <int?>[null, 0, 1000, 999999999999]) {
        expect(DomainValidation.isValidMonetary(value, 'VND'), isTrue);

        expect(
          () => DomainValidation.validateMonetary(value, 'VND'),
          returnsNormally,
        );
      }

      expect(
        () => DomainValidation.validateMonetary(null, null),
        returnsNormally,
      );
    });

    test('DVT-32 - Throwing APIs reject invalid inputs', () {
      void verify<T>(
        List<T> values,
        bool Function(T) isValid,
        void Function(T) validate,
      ) {
        for (final value in values) {
          expect(isValid(value), isFalse);

          expect(() => validate(value), throwsArgumentError, reason: '$value');
        }
      }

      verify<String>(
        ['', '   ', 'a' * 41],
        DomainValidation.isValidName,
        DomainValidation.validateName,
      );

      verify<String?>(
        ['a' * 321],
        DomainValidation.isValidNote,
        DomainValidation.validateNote,
      );

      verify<String?>(
        ['', ' ', 'a' * 13],
        DomainValidation.isValidCurrency,
        DomainValidation.validateCurrency,
      );

      verify<String>(
        ['2026-02-29', '2026-2-01', '0000-01-01'],
        DomainValidation.isValidCalendarDate,
        DomainValidation.validateCalendarDate,
      );

      verify<int>(
        [0, -1],
        DomainValidation.isValidEntityId,
        DomainValidation.validateEntityId,
      );

      verify<int>(
        [-1, 6],
        DomainValidation.isValidRating,
        DomainValidation.validateRating,
      );

      verify<int?>(
        [-1, 1000000000000],
        DomainValidation.isValidMonetaryValue,
        DomainValidation.validateMonetaryValue,
      );

      final invalidMonetaryCases = <(int?, String?)>[
        (0, null),
        (1000, null),
        (1000, ''),
        (null, ' '),
        (null, 'a' * 13),
        (-1, 'VND'),
        (1000000000000, 'VND'),
      ];

      for (final (value, currency) in invalidMonetaryCases) {
        expect(DomainValidation.isValidMonetary(value, currency), isFalse);

        expect(
          () => DomainValidation.validateMonetary(value, currency),
          throwsArgumentError,
        );
      }
    });
  });
}
