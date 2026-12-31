import '../validation/domain_validation.dart';

/// Shared domain rules for classifying daily plans.
///
/// All dates must be valid local calendar dates in YYYY-MM-DD format.
///
/// The reference date is supplied by the caller. This class does not
/// determine the current date or evaluate clock integrity.
class PlanLifecycleRules {
  PlanLifecycleRules._();

  /// Returns whether the plan date is before the reference date.
  static bool isPast({
    required String planDate,
    required String referenceDate,
  }) {
    _validateDates(planDate: planDate, referenceDate: referenceDate);

    return planDate.compareTo(referenceDate) < 0;
  }

  /// Returns whether the plan date matches the reference date.
  static bool isToday({
    required String planDate,
    required String referenceDate,
  }) {
    _validateDates(planDate: planDate, referenceDate: referenceDate);

    return planDate == referenceDate;
  }

  /// Returns whether the plan date is after the reference date.
  static bool isFuture({
    required String planDate,
    required String referenceDate,
  }) {
    _validateDates(planDate: planDate, referenceDate: referenceDate);

    return planDate.compareTo(referenceDate) > 0;
  }

  /// Returns whether a valid plan belongs to historical data.
  ///
  /// Past plans are historical regardless of their rating.
  /// Today's plans are historical only when rated.
  static bool isHistorical({
    required String planDate,
    required String referenceDate,
    required int rating,
  }) {
    validateRatingForDate(
      planDate: planDate,
      referenceDate: referenceDate,
      rating: rating,
    );

    return planDate.compareTo(referenceDate) < 0 ||
        (planDate == referenceDate && rating > 0);
  }

  /// Returns whether a valid plan belongs to active planning data.
  ///
  /// Active plans include unrated plans for today and future plans.
  static bool isActive({
    required String planDate,
    required String referenceDate,
    required int rating,
  }) {
    return !isHistorical(
      planDate: planDate,
      referenceDate: referenceDate,
      rating: rating,
    );
  }

  /// Validates the relationship between the plan date and its rating.
  ///
  /// Future plans must remain unrated.
  static void validateRatingForDate({
    required String planDate,
    required String referenceDate,
    required int rating,
  }) {
    _validateDates(planDate: planDate, referenceDate: referenceDate);

    DomainValidation.validateRating(rating);

    if (planDate.compareTo(referenceDate) > 0 && rating != 0) {
      throw ArgumentError.value(
        rating,
        'rating',
        'Future plans must remain unrated.',
      );
    }
  }

  static void _validateDates({
    required String planDate,
    required String referenceDate,
  }) {
    DomainValidation.validateCalendarDate(planDate);
    DomainValidation.validateCalendarDate(referenceDate);
  }
}
