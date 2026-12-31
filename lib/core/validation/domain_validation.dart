import 'package:characters/characters.dart';

class DomainValidation {
  DomainValidation._();

  // --------------------------------------------------
  // Domain limits
  // --------------------------------------------------

  static const int maxNameLength = 40;
  static const int maxNoteLength = 320;
  static const int maxCurrencyLength = 12;

  static const int minMonetaryValue = 0;
  static const int maxMonetaryValue = 999999999999;

  static const int minRating = 0;
  static const int maxRating = 5;

  static final RegExp _calendarDatePattern = RegExp(
    r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$',
  );

  // --------------------------------------------------
  // Text validation
  // --------------------------------------------------

  static bool isValidName(String value) {
    return value.trim().isNotEmpty && value.characters.length <= maxNameLength;
  }

  static bool isValidNote(String? value) {
    return value == null || value.characters.length <= maxNoteLength;
  }

  static bool isValidCurrency(String? value) {
    return value == null ||
        (value.trim().isNotEmpty &&
            value.characters.length <= maxCurrencyLength);
  }

  // --------------------------------------------------
  // Calendar date validation
  // --------------------------------------------------

  static bool isValidCalendarDate(String value) {
    if (value.length != 10 || !_calendarDatePattern.hasMatch(value)) {
      return false;
    }

    final year = int.parse(value.substring(0, 4));
    final month = int.parse(value.substring(5, 7));
    final day = int.parse(value.substring(8, 10));

    if (year < 1 || year > 9999) {
      return false;
    }

    if (month < 1 || month > 12) {
      return false;
    }

    if (day < 1 || day > 31) {
      return false;
    }

    final date = DateTime.utc(year, month, day);

    return date.year == year && date.month == month && date.day == day;
  }

  // --------------------------------------------------
  // Numeric validation
  // --------------------------------------------------

  static bool isValidEntityId(int value) {
    return value > 0;
  }

  static bool isValidRating(int value) {
    return value >= minRating && value <= maxRating;
  }

  static bool isValidMonetaryValue(int? value) {
    return value == null ||
        (value >= minMonetaryValue && value <= maxMonetaryValue);
  }

  // --------------------------------------------------
  // Cross-field validation
  // --------------------------------------------------

  static bool isValidMonetary(int? value, String? currency) {
    if (!isValidMonetaryValue(value)) {
      return false;
    }

    if (!isValidCurrency(currency)) {
      return false;
    }

    if (value != null && currency == null) {
      return false;
    }

    return true;
  }

  // --------------------------------------------------
  // Throwing text validation
  // --------------------------------------------------

  static void validateName(String value) {
    if (!isValidName(value)) {
      throw ArgumentError.value(
        value,
        'name',
        'Must be nonblank and contain at most '
            '$maxNameLength graphemes.',
      );
    }
  }

  static void validateNote(String? value) {
    if (!isValidNote(value)) {
      throw ArgumentError.value(
        value,
        'note',
        'Must contain at most $maxNoteLength graphemes.',
      );
    }
  }

  static void validateCurrency(String? value) {
    if (!isValidCurrency(value)) {
      throw ArgumentError.value(
        value,
        'currency',
        'Must be null or nonblank and contain at most '
            '$maxCurrencyLength graphemes.',
      );
    }
  }

  // --------------------------------------------------
  // Throwing calendar date validation
  // --------------------------------------------------

  static void validateCalendarDate(String value) {
    if (!isValidCalendarDate(value)) {
      throw ArgumentError.value(
        value,
        'date',
        'Must be a valid calendar date in YYYY-MM-DD '
            'format, with year between 0001 and 9999.',
      );
    }
  }

  // --------------------------------------------------
  // Throwing numeric validation
  // --------------------------------------------------

  static void validateEntityId(int value) {
    if (!isValidEntityId(value)) {
      throw ArgumentError.value(value, 'id', 'Must be a positive integer.');
    }
  }

  static void validateRating(int value) {
    if (!isValidRating(value)) {
      throw ArgumentError.value(
        value,
        'rating',
        'Must be between $minRating and $maxRating.',
      );
    }
  }

  static void validateMonetaryValue(int? value) {
    if (!isValidMonetaryValue(value)) {
      throw ArgumentError.value(
        value,
        'monetaryValue',
        'Must be null or between '
            '$minMonetaryValue and $maxMonetaryValue.',
      );
    }
  }

  // --------------------------------------------------
  // Throwing cross-field validation
  // --------------------------------------------------

  static void validateMonetary(int? value, String? currency) {
    validateMonetaryValue(value);
    validateCurrency(currency);

    if (value != null && currency == null) {
      throw ArgumentError.value(
        currency,
        'currency',
        'Currency is required when a monetary value '
            'is provided.',
      );
    }
  }
}
