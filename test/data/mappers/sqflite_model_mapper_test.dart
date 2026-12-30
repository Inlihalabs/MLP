import 'package:flutter_test/flutter_test.dart';
import 'package:my_look_planner/data/database/database_schema.dart';
import 'package:my_look_planner/data/mappers/sqflite_model_mapper.dart';
import 'package:my_look_planner/models/collection_object.dart';
import 'package:my_look_planner/models/daily_plan.dart';
import 'package:my_look_planner/models/group_configuration.dart';
import 'package:my_look_planner/models/plan_selection.dart';
import 'package:my_look_planner/models/system_group.dart';

void main() {
  const timestamp = 1798588800000;
  const maxMoney = DatabaseSchema.maxMonetaryValue;

  const object = CollectionObject(
    objectId: 101,
    group: SystemGroup.clothes,
    name: 'Blue Shirt',
    note: 'Favorite shirt',
    status: CollectionObjectStatus.available,
    imageRef: 'image.png',
    createdAt: timestamp,
    purchaseValue: 150000000,
    purchaseCurrency: 'VND',
    purchaseDate: '2026-12-30',
  );

  const plan = DailyPlan(
    planId: 201,
    planDate: '2026-12-30',
    name: 'Daily Outfit',
    note: 'Office',
    rating: 4,
    createdAt: timestamp,
  );

  const selection = PlanSelection(
    planId: 201,
    objectId: 101,
    serviceCost: 50000000,
    serviceCurrency: 'VND',
  );

  const configuration = GroupConfiguration(
    group: SystemGroup.hair,
    enabled: true,
  );

  Map<String, Object?> objectRow() =>
      SqfliteModelMapper.collectionToRow(object);

  Map<String, Object?> planRow() => SqfliteModelMapper.planToRow(plan);

  Map<String, Object?> selectionRow() =>
      SqfliteModelMapper.selectionToRow(selection);

  Map<String, Object?> configurationRow() =>
      SqfliteModelMapper.configurationToRow(configuration);

  group('Collection Object Mapping', () {
    test('SMT-01: exact collection row mapping', () {
      expect(objectRow(), {
        'object_id': 101,
        'group_id': 'clothes',
        'name': 'Blue Shirt',
        'note': 'Favorite shirt',
        'status': 0,
        'image_ref': 'image.png',
        'created_at': timestamp,
        'purchase_value': 150000000,
        'purchase_currency': 'VND',
        'purchase_date': '2026-12-30',
      });
    });

    test('SMT-02: collection round-trip', () {
      final restored = SqfliteModelMapper.collectionFromRow(objectRow());

      expect(restored.objectId, object.objectId);
      expect(restored.group, object.group);
      expect(restored.name, object.name);
      expect(restored.note, object.note);
      expect(restored.status, object.status);
      expect(restored.imageRef, object.imageRef);
      expect(restored.createdAt, object.createdAt);
      expect(restored.purchaseValue, object.purchaseValue);
      expect(restored.purchaseCurrency, object.purchaseCurrency);
      expect(restored.purchaseDate, object.purchaseDate);

      expect(SqfliteModelMapper.collectionToRow(restored), objectRow());
    });

    test('SMT-03: nullable collection fields are preserved', () {
      final value = object.copyWith(
        note: null,
        imageRef: null,
        purchaseValue: null,
        purchaseCurrency: null,
        purchaseDate: null,
      );

      final row = SqfliteModelMapper.collectionToRow(value);
      final restored = SqfliteModelMapper.collectionFromRow(row);

      for (final key in [
        'note',
        'image_ref',
        'purchase_value',
        'purchase_currency',
        'purchase_date',
      ]) {
        expect(row.containsKey(key), isTrue);
        expect(row[key], isNull);
      }

      expect(restored.note, isNull);
      expect(restored.imageRef, isNull);
      expect(restored.purchaseValue, isNull);
      expect(restored.purchaseCurrency, isNull);
      expect(restored.purchaseDate, isNull);
    });

    test('SMT-04: explicit status mapping', () {
      for (final status in CollectionObjectStatus.values) {
        final value = object.copyWith(status: status);
        final row = SqfliteModelMapper.collectionToRow(value);

        expect(
          row['status'],
          status == CollectionObjectStatus.available ? 0 : 1,
        );

        expect(SqfliteModelMapper.collectionFromRow(row).status, status);
      }

      for (final invalid in [-1, 2, 99]) {
        expect(
          () => SqfliteModelMapper.collectionFromRow(
            objectRow()..['status'] = invalid,
          ),
          throwsStateError,
        );
      }
    });

    test('SMT-05: system group mapping', () {
      for (final group in SystemGroup.values) {
        final value = object.copyWith(group: group);
        final row = SqfliteModelMapper.collectionToRow(value);

        expect(row['group_id'], group.id);

        expect(SqfliteModelMapper.collectionFromRow(row).group, group);
      }

      for (final invalid in ['', 'unknown', 'Clothes']) {
        expect(
          () => SqfliteModelMapper.collectionFromRow(
            objectRow()..['group_id'] = invalid,
          ),
          throwsStateError,
        );
      }
    });

    test('SMT-06: positive collection ID validation', () {
      for (final invalid in [0, -1]) {
        final value = CollectionObject(
          objectId: invalid,
          group: SystemGroup.clothes,
          name: 'Invalid ID',
          createdAt: timestamp,
        );

        expect(
          () => SqfliteModelMapper.collectionToRow(value),
          throwsStateError,
        );

        expect(
          () => SqfliteModelMapper.collectionFromRow(
            objectRow()..['object_id'] = invalid,
          ),
          throwsStateError,
        );
      }
    });

    test('SMT-07: purchase monetary validation', () {
      for (final valid in [0, 1, maxMoney]) {
        final value = object.copyWith(purchaseValue: valid);
        final row = SqfliteModelMapper.collectionToRow(value);

        expect(row['purchase_value'], valid);

        expect(SqfliteModelMapper.collectionFromRow(row).purchaseValue, valid);
      }

      for (final invalid in [-1, maxMoney + 1]) {
        expect(
          () => SqfliteModelMapper.collectionToRow(
            object.copyWith(purchaseValue: invalid),
          ),
          throwsStateError,
        );

        expect(
          () => SqfliteModelMapper.collectionFromRow(
            objectRow()..['purchase_value'] = invalid,
          ),
          throwsStateError,
        );
      }

      expect(
        () => SqfliteModelMapper.collectionToRow(
          object.copyWith(purchaseCurrency: null),
        ),
        throwsStateError,
      );

      expect(
        () => SqfliteModelMapper.collectionFromRow(
          objectRow()..['purchase_currency'] = null,
        ),
        throwsStateError,
      );
    });
  });

  group('Daily Plan Mapping', () {
    test('SMT-08: exact daily plan row mapping', () {
      expect(planRow(), {
        'plan_id': 201,
        'plan_date': '2026-12-30',
        'name': 'Daily Outfit',
        'note': 'Office',
        'rating': 4,
        'created_at': timestamp,
      });
    });

    test('SMT-09: daily plan round-trip', () {
      final restored = SqfliteModelMapper.planFromRow(planRow());

      expect(restored.planId, plan.planId);
      expect(restored.planDate, plan.planDate);
      expect(restored.name, plan.name);
      expect(restored.note, plan.note);
      expect(restored.rating, plan.rating);
      expect(restored.createdAt, plan.createdAt);

      expect(SqfliteModelMapper.planToRow(restored), planRow());
    });

    test('SMT-10: nullable note and unrated plan', () {
      final value = plan.copyWith(note: null, rating: 0);

      final row = SqfliteModelMapper.planToRow(value);
      final restored = SqfliteModelMapper.planFromRow(row);

      expect(row.containsKey('note'), isTrue);
      expect(row['note'], isNull);
      expect(row['rating'], 0);
      expect(restored.note, isNull);
      expect(restored.isRated, isFalse);
    });

    test('SMT-11: rating boundary validation', () {
      for (var rating = 0; rating <= 5; rating++) {
        final row = SqfliteModelMapper.planToRow(plan.copyWith(rating: rating));

        expect(row['rating'], rating);

        expect(SqfliteModelMapper.planFromRow(row).rating, rating);
      }

      for (final invalid in [-1, 6, 99]) {
        expect(
          () => SqfliteModelMapper.planToRow(plan.copyWith(rating: invalid)),
          throwsStateError,
        );

        expect(
          () => SqfliteModelMapper.planFromRow(planRow()..['rating'] = invalid),
          throwsStateError,
        );
      }
    });

    test('SMT-12: positive plan ID validation', () {
      for (final invalid in [0, -1]) {
        final value = DailyPlan(
          planId: invalid,
          planDate: plan.planDate,
          name: plan.name,
          createdAt: timestamp,
        );

        expect(() => SqfliteModelMapper.planToRow(value), throwsStateError);

        expect(
          () =>
              SqfliteModelMapper.planFromRow(planRow()..['plan_id'] = invalid),
          throwsStateError,
        );
      }
    });
  });

  group('Plan Selection Mapping', () {
    test('SMT-13: exact plan selection row mapping', () {
      expect(selectionRow(), {
        'plan_id': 201,
        'object_id': 101,
        'service_cost': 50000000,
        'service_currency': 'VND',
      });
    });

    test('SMT-14: plan selection round-trip', () {
      final restored = SqfliteModelMapper.selectionFromRow(selectionRow());

      expect(restored.planId, selection.planId);
      expect(restored.objectId, selection.objectId);
      expect(restored.serviceCost, selection.serviceCost);
      expect(restored.serviceCurrency, selection.serviceCurrency);

      expect(SqfliteModelMapper.selectionToRow(restored), selectionRow());
    });

    test('SMT-15: nullable service values are preserved', () {
      final value = selection.copyWith(
        serviceCost: null,
        serviceCurrency: null,
      );

      final row = SqfliteModelMapper.selectionToRow(value);
      final restored = SqfliteModelMapper.selectionFromRow(row);

      expect(row.containsKey('service_cost'), isTrue);
      expect(row.containsKey('service_currency'), isTrue);
      expect(row['service_cost'], isNull);
      expect(row['service_currency'], isNull);
      expect(restored.serviceCost, isNull);
      expect(restored.serviceCurrency, isNull);
    });

    test('SMT-16: composite identity validation', () {
      for (final invalid in [0, -1]) {
        expect(
          () => SqfliteModelMapper.selectionToRow(
            PlanSelection(planId: invalid, objectId: selection.objectId),
          ),
          throwsStateError,
        );

        expect(
          () => SqfliteModelMapper.selectionToRow(
            PlanSelection(planId: selection.planId, objectId: invalid),
          ),
          throwsStateError,
        );

        for (final key in ['plan_id', 'object_id']) {
          expect(
            () => SqfliteModelMapper.selectionFromRow(
              selectionRow()..[key] = invalid,
            ),
            throwsStateError,
          );
        }
      }
    });

    test('SMT-17: service monetary validation', () {
      for (final valid in [0, 1, maxMoney]) {
        final row = SqfliteModelMapper.selectionToRow(
          selection.copyWith(serviceCost: valid),
        );

        expect(row['service_cost'], valid);

        expect(SqfliteModelMapper.selectionFromRow(row).serviceCost, valid);
      }

      for (final invalid in [-1, maxMoney + 1]) {
        expect(
          () => SqfliteModelMapper.selectionToRow(
            selection.copyWith(serviceCost: invalid),
          ),
          throwsStateError,
        );

        expect(
          () => SqfliteModelMapper.selectionFromRow(
            selectionRow()..['service_cost'] = invalid,
          ),
          throwsStateError,
        );
      }

      expect(
        () => SqfliteModelMapper.selectionToRow(
          selection.copyWith(serviceCurrency: null),
        ),
        throwsStateError,
      );

      expect(
        () => SqfliteModelMapper.selectionFromRow(
          selectionRow()..['service_currency'] = null,
        ),
        throwsStateError,
      );
    });
  });

  group('Group Configuration Mapping', () {
    test('SMT-18: exact configuration row mapping', () {
      expect(configurationRow(), {'group_id': 'hair', 'enabled': 1});

      expect(
        SqfliteModelMapper.configurationToRow(
          configuration.copyWith(enabled: false),
        ),
        {'group_id': 'hair', 'enabled': 0},
      );
    });

    test('SMT-19: all groups and enabled states round-trip', () {
      for (final group in SystemGroup.values) {
        for (final enabled in [true, false]) {
          final value = GroupConfiguration(group: group, enabled: enabled);

          final row = SqfliteModelMapper.configurationToRow(value);

          final restored = SqfliteModelMapper.configurationFromRow(row);

          expect(row['group_id'], group.id);
          expect(row['enabled'], enabled ? 1 : 0);
          expect(restored.group, group);
          expect(restored.enabled, enabled);
        }
      }
    });

    test('SMT-20: invalid enabled values are rejected', () {
      for (final invalid in [-1, 2, 99]) {
        expect(
          () => SqfliteModelMapper.configurationFromRow(
            configurationRow()..['enabled'] = invalid,
          ),
          throwsStateError,
        );
      }
    });

    test('SMT-21: unknown configuration groups are rejected', () {
      for (final invalid in ['', 'unknown', 'Hair']) {
        expect(
          () => SqfliteModelMapper.configurationFromRow(
            configurationRow()..['group_id'] = invalid,
          ),
          throwsStateError,
        );
      }
    });
  });

  group('Strict Field Reading', () {
    final cases =
        <
          ({
            Map<String, Object?> Function() createRow,
            Object Function(Map<String, Object?>) read,
            List<String> requiredKeys,
            List<String> nullableKeys,
          })
        >[
          (
            createRow: objectRow,
            read: SqfliteModelMapper.collectionFromRow,
            requiredKeys: [
              'object_id',
              'group_id',
              'name',
              'status',
              'created_at',
            ],
            nullableKeys: [
              'note',
              'image_ref',
              'purchase_value',
              'purchase_currency',
              'purchase_date',
            ],
          ),
          (
            createRow: planRow,
            read: SqfliteModelMapper.planFromRow,
            requiredKeys: [
              'plan_id',
              'plan_date',
              'name',
              'rating',
              'created_at',
            ],
            nullableKeys: ['note'],
          ),
          (
            createRow: selectionRow,
            read: SqfliteModelMapper.selectionFromRow,
            requiredKeys: ['plan_id', 'object_id'],
            nullableKeys: ['service_cost', 'service_currency'],
          ),
          (
            createRow: configurationRow,
            read: SqfliteModelMapper.configurationFromRow,
            requiredKeys: ['group_id', 'enabled'],
            nullableKeys: [],
          ),
        ];

    test('SMT-22: missing required columns are rejected', () {
      for (final entry in cases) {
        for (final key in entry.requiredKeys) {
          final row = entry.createRow()..remove(key);

          expect(
            () => entry.read(row),
            throwsStateError,
            reason: 'Missing required column: $key',
          );
        }
      }
    });

    test('SMT-23: missing nullable columns are rejected', () {
      for (final entry in cases) {
        for (final key in entry.nullableKeys) {
          final row = entry.createRow()..remove(key);

          expect(
            () => entry.read(row),
            throwsStateError,
            reason: 'Missing nullable column: $key',
          );
        }
      }
    });

    test('SMT-24: null required values are rejected', () {
      for (final entry in cases) {
        for (final key in entry.requiredKeys) {
          final row = entry.createRow()..[key] = null;

          expect(
            () => entry.read(row),
            throwsStateError,
            reason: 'Null required column: $key',
          );
        }
      }
    });

    test('SMT-25: incorrect field types are rejected', () {
      for (final entry in cases) {
        final keys = [...entry.requiredKeys, ...entry.nullableKeys];

        for (final key in keys) {
          final original = entry.createRow()[key];

          final invalidValues = original is int
              ? <Object>['1', 1.0, true]
              : <Object>[1, 1.0, true];

          for (final invalid in invalidValues) {
            final row = entry.createRow()..[key] = invalid;

            expect(
              () => entry.read(row),
              throwsStateError,
              reason:
                  'Invalid type for $key: '
                  '${invalid.runtimeType}',
            );
          }
        }
      }
    });
  });
}
