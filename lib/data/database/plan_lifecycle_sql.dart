import '../../core/validation/domain_validation.dart';

/// Shared SQL predicates for daily plan lifecycle classification.
///
/// Predicates use two positional parameters containing the same
/// reference date.
///
/// Table aliases must be internal SQL identifiers, not user input.
///
/// These predicates classify persisted records. They do not validate
/// the relationship between a plan date and its rating.
class PlanLifecycleSql {
  PlanLifecycleSql._();

  static final RegExp _aliasPattern = RegExp(r'^[a-zA-Z_][a-zA-Z0-9_]*$');

  /// SQL predicate matching historical plans.
  static String historical({String? alias}) {
    final prefix = _columnPrefix(alias);
    final planDate = '${prefix}plan_date';
    final rating = '${prefix}rating';

    return '($planDate < ? '
        'OR ($planDate = ? AND $rating > 0))';
  }

  /// SQL predicate matching active plans.
  static String active({String? alias}) {
    final prefix = _columnPrefix(alias);
    final planDate = '${prefix}plan_date';
    final rating = '${prefix}rating';

    return '($planDate > ? '
        'OR ($planDate = ? AND $rating = 0))';
  }

  /// Returns the bound arguments required by either predicate.
  static List<Object?> arguments(String referenceDate) {
    DomainValidation.validateCalendarDate(referenceDate);

    return List<Object?>.unmodifiable([referenceDate, referenceDate]);
  }

  static String _columnPrefix(String? alias) {
    if (alias == null) {
      return '';
    }

    final match = _aliasPattern.firstMatch(alias);

    if (match == null || match.end != alias.length) {
      throw ArgumentError.value(alias, 'alias', 'Invalid SQL table alias.');
    }

    return '$alias.';
  }
}
