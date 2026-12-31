import 'package:flutter_test/flutter_test.dart';
import 'package:my_look_planner/core/lifecycle/plan_lifecycle_rules.dart';

void main() {
  const yesterday = '2026-12-30';
  const today = '2026-12-31';
  const tomorrow = '2027-01-01';

  group('PlanLifecycleRules', () {
    test('LC-01: classifies a past date correctly', () {
      expect(
        PlanLifecycleRules.isPast(planDate: yesterday, referenceDate: today),
        isTrue,
      );

      expect(
        PlanLifecycleRules.isToday(planDate: yesterday, referenceDate: today),
        isFalse,
      );

      expect(
        PlanLifecycleRules.isFuture(planDate: yesterday, referenceDate: today),
        isFalse,
      );
    });

    test('LC-02: classifies today correctly', () {
      expect(
        PlanLifecycleRules.isPast(planDate: today, referenceDate: today),
        isFalse,
      );

      expect(
        PlanLifecycleRules.isToday(planDate: today, referenceDate: today),
        isTrue,
      );

      expect(
        PlanLifecycleRules.isFuture(planDate: today, referenceDate: today),
        isFalse,
      );
    });

    test('LC-03: classifies a future date correctly', () {
      expect(
        PlanLifecycleRules.isPast(planDate: tomorrow, referenceDate: today),
        isFalse,
      );

      expect(
        PlanLifecycleRules.isToday(planDate: tomorrow, referenceDate: today),
        isFalse,
      );

      expect(
        PlanLifecycleRules.isFuture(planDate: tomorrow, referenceDate: today),
        isTrue,
      );
    });

    test('LC-04: unrated past plan is historical', () {
      expect(
        PlanLifecycleRules.isHistorical(
          planDate: yesterday,
          referenceDate: today,
          rating: 0,
        ),
        isTrue,
      );

      expect(
        PlanLifecycleRules.isActive(
          planDate: yesterday,
          referenceDate: today,
          rating: 0,
        ),
        isFalse,
      );
    });

    test('LC-05: all rated past plans are historical', () {
      for (var rating = 1; rating <= 5; rating++) {
        expect(
          PlanLifecycleRules.isHistorical(
            planDate: yesterday,
            referenceDate: today,
            rating: rating,
          ),
          isTrue,
        );

        expect(
          PlanLifecycleRules.isActive(
            planDate: yesterday,
            referenceDate: today,
            rating: rating,
          ),
          isFalse,
        );
      }
    });

    test('LC-06: unrated today plan is active', () {
      expect(
        PlanLifecycleRules.isActive(
          planDate: today,
          referenceDate: today,
          rating: 0,
        ),
        isTrue,
      );

      expect(
        PlanLifecycleRules.isHistorical(
          planDate: today,
          referenceDate: today,
          rating: 0,
        ),
        isFalse,
      );
    });

    test('LC-07: all rated today plans are historical', () {
      for (var rating = 1; rating <= 5; rating++) {
        expect(
          PlanLifecycleRules.isHistorical(
            planDate: today,
            referenceDate: today,
            rating: rating,
          ),
          isTrue,
        );

        expect(
          PlanLifecycleRules.isActive(
            planDate: today,
            referenceDate: today,
            rating: rating,
          ),
          isFalse,
        );
      }
    });

    test('LC-08: unrated future plan is active', () {
      expect(
        PlanLifecycleRules.isActive(
          planDate: tomorrow,
          referenceDate: today,
          rating: 0,
        ),
        isTrue,
      );

      expect(
        PlanLifecycleRules.isHistorical(
          planDate: tomorrow,
          referenceDate: today,
          rating: 0,
        ),
        isFalse,
      );
    });

    test('LC-09: future plans must remain unrated', () {
      expect(
        () => PlanLifecycleRules.validateRatingForDate(
          planDate: tomorrow,
          referenceDate: today,
          rating: 0,
        ),
        returnsNormally,
      );

      for (var rating = 1; rating <= 5; rating++) {
        expect(
          () => PlanLifecycleRules.validateRatingForDate(
            planDate: tomorrow,
            referenceDate: today,
            rating: rating,
          ),
          throwsArgumentError,
        );
      }
    });

    test('LC-10: rejects invalid future lifecycle states', () {
      for (var rating = 1; rating <= 5; rating++) {
        expect(
          () => PlanLifecycleRules.isHistorical(
            planDate: tomorrow,
            referenceDate: today,
            rating: rating,
          ),
          throwsArgumentError,
        );

        expect(
          () => PlanLifecycleRules.isActive(
            planDate: tomorrow,
            referenceDate: today,
            rating: rating,
          ),
          throwsArgumentError,
        );
      }
    });

    test('LC-11: rejects negative ratings', () {
      for (final date in [yesterday, today, tomorrow]) {
        expect(
          () => PlanLifecycleRules.validateRatingForDate(
            planDate: date,
            referenceDate: today,
            rating: -1,
          ),
          throwsArgumentError,
        );

        expect(
          () => PlanLifecycleRules.isHistorical(
            planDate: date,
            referenceDate: today,
            rating: -1,
          ),
          throwsArgumentError,
        );

        expect(
          () => PlanLifecycleRules.isActive(
            planDate: date,
            referenceDate: today,
            rating: -1,
          ),
          throwsArgumentError,
        );
      }
    });

    test('LC-12: rejects ratings above maximum', () {
      for (final date in [yesterday, today, tomorrow]) {
        expect(
          () => PlanLifecycleRules.validateRatingForDate(
            planDate: date,
            referenceDate: today,
            rating: 6,
          ),
          throwsArgumentError,
        );

        expect(
          () => PlanLifecycleRules.isHistorical(
            planDate: date,
            referenceDate: today,
            rating: 6,
          ),
          throwsArgumentError,
        );

        expect(
          () => PlanLifecycleRules.isActive(
            planDate: date,
            referenceDate: today,
            rating: 6,
          ),
          throwsArgumentError,
        );
      }
    });

    test('LC-13: rejects invalid plan dates', () {
      const invalidDates = [
        '',
        '2026-2-01',
        '2026-02-30',
        '2026-13-01',
        '2026-00-01',
        '2026-12-00',
        '0000-01-01',
        '10000-01-01',
        '2026-12-31T00:00:00',
        ' 2026-12-31',
        '2026-12-31\n',
      ];

      for (final date in invalidDates) {
        expectAllMethodsRejectDates(planDate: date, referenceDate: today);
      }
    });

    test('LC-14: rejects invalid reference dates', () {
      const invalidDates = [
        '',
        '2026-12-32',
        '2026-02-29',
        '2026-1-01',
        '31/12/2026',
        '0000-01-01',
        '2026-12-31 ',
      ];

      for (final date in invalidDates) {
        expectAllMethodsRejectDates(planDate: today, referenceDate: date);
      }
    });

    test('LC-15: handles month boundaries', () {
      expect(
        PlanLifecycleRules.isPast(
          planDate: '2026-04-30',
          referenceDate: '2026-05-01',
        ),
        isTrue,
      );

      expect(
        PlanLifecycleRules.isFuture(
          planDate: '2026-05-01',
          referenceDate: '2026-04-30',
        ),
        isTrue,
      );

      expect(
        PlanLifecycleRules.isHistorical(
          planDate: '2026-04-30',
          referenceDate: '2026-05-01',
          rating: 0,
        ),
        isTrue,
      );
    });

    test('LC-16: handles year boundaries', () {
      expect(
        PlanLifecycleRules.isPast(
          planDate: '2026-12-31',
          referenceDate: '2027-01-01',
        ),
        isTrue,
      );

      expect(
        PlanLifecycleRules.isFuture(
          planDate: '2027-01-01',
          referenceDate: '2026-12-31',
        ),
        isTrue,
      );

      expect(
        PlanLifecycleRules.isActive(
          planDate: '2027-01-01',
          referenceDate: '2026-12-31',
          rating: 0,
        ),
        isTrue,
      );
    });

    test('LC-17: handles leap year boundaries', () {
      expect(
        PlanLifecycleRules.isFuture(
          planDate: '2028-02-29',
          referenceDate: '2028-02-28',
        ),
        isTrue,
      );

      expect(
        PlanLifecycleRules.isPast(
          planDate: '2028-02-29',
          referenceDate: '2028-03-01',
        ),
        isTrue,
      );

      expect(
        PlanLifecycleRules.isToday(
          planDate: '2028-02-29',
          referenceDate: '2028-02-29',
        ),
        isTrue,
      );

      expect(
        PlanLifecycleRules.isHistorical(
          planDate: '2028-02-29',
          referenceDate: '2028-03-01',
          rating: 0,
        ),
        isTrue,
      );
    });

    test('LC-18: lifecycle states are mutually exclusive', () {
      var historicalCount = 0;
      var activeCount = 0;
      var validStateCount = 0;

      for (final date in [yesterday, today, tomorrow]) {
        for (var rating = 0; rating <= 5; rating++) {
          if (date == tomorrow && rating > 0) {
            continue;
          }

          expect(
            () => PlanLifecycleRules.validateRatingForDate(
              planDate: date,
              referenceDate: today,
              rating: rating,
            ),
            returnsNormally,
          );

          final historical = PlanLifecycleRules.isHistorical(
            planDate: date,
            referenceDate: today,
            rating: rating,
          );

          final active = PlanLifecycleRules.isActive(
            planDate: date,
            referenceDate: today,
            rating: rating,
          );

          final expectedHistorical =
              date.compareTo(today) < 0 || (date == today && rating > 0);

          expect(historical, expectedHistorical);
          expect(active, !expectedHistorical);
          expect(historical, isNot(active));

          if (historical) {
            historicalCount++;
          }

          if (active) {
            activeCount++;
          }

          validStateCount++;
        }
      }

      expect(validStateCount, 13);
      expect(historicalCount, 11);
      expect(activeCount, 2);
    });
  });
}

/// Verifies that every public lifecycle method rejects invalid dates.
void expectAllMethodsRejectDates({
  required String planDate,
  required String referenceDate,
}) {
  expect(
    () => PlanLifecycleRules.isPast(
      planDate: planDate,
      referenceDate: referenceDate,
    ),
    throwsArgumentError,
  );

  expect(
    () => PlanLifecycleRules.isToday(
      planDate: planDate,
      referenceDate: referenceDate,
    ),
    throwsArgumentError,
  );

  expect(
    () => PlanLifecycleRules.isFuture(
      planDate: planDate,
      referenceDate: referenceDate,
    ),
    throwsArgumentError,
  );

  expect(
    () => PlanLifecycleRules.isHistorical(
      planDate: planDate,
      referenceDate: referenceDate,
      rating: 0,
    ),
    throwsArgumentError,
  );

  expect(
    () => PlanLifecycleRules.isActive(
      planDate: planDate,
      referenceDate: referenceDate,
      rating: 0,
    ),
    throwsArgumentError,
  );

  expect(
    () => PlanLifecycleRules.validateRatingForDate(
      planDate: planDate,
      referenceDate: referenceDate,
      rating: 0,
    ),
    throwsArgumentError,
  );
}
