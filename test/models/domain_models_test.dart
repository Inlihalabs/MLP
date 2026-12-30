import 'package:flutter_test/flutter_test.dart';
import 'package:my_look_planner/models/collection_object.dart';
import 'package:my_look_planner/models/daily_plan.dart';
import 'package:my_look_planner/models/group_configuration.dart';
import 'package:my_look_planner/models/plan_selection.dart';
import 'package:my_look_planner/models/system_group.dart';

void main() {
  const object = CollectionObject(
    objectId: 1,
    group: SystemGroup.clothes,
    name: 'Blue Shirt',
    note: 'Favorite shirt',
    imageRef: 'image.png',
    createdAt: 1798588800000,
    purchaseValue: 150000000,
    purchaseCurrency: 'VND',
    purchaseDate: '2026-12-30',
  );

  const plan = DailyPlan(
    planId: 1,
    planDate: '2026-12-30',
    name: 'Daily Outfit',
    note: 'Office',
    rating: 4,
    createdAt: 1798588800000,
  );

  const selection = PlanSelection(
    planId: 1,
    objectId: 1,
    serviceCost: 50000000,
    serviceCurrency: 'VND',
  );

  group('SystemGroup', () {
    test('DMT-01: exact system group IDs', () {
      expect(SystemGroup.values.map((group) => group.id).toList(), [
        'clothes',
        'footwear',
        'accessories',
        'bags',
        'fragrances',
        'cosmetics',
        'hair',
        'nails',
        'makeup',
        'beard',
      ]);
    });

    test('DMT-02: group IDs are unique', () {
      final ids = SystemGroup.values.map((group) => group.id).toSet();

      expect(ids.length, 10);
    });

    test('DMT-03: item and style classification', () {
      expect(SystemGroup.values.where((group) => group.isItem).toList(), [
        SystemGroup.clothes,
        SystemGroup.footwear,
        SystemGroup.accessories,
        SystemGroup.bags,
        SystemGroup.fragrances,
        SystemGroup.cosmetics,
      ]);

      expect(SystemGroup.values.where((group) => group.isStyle).toList(), [
        SystemGroup.hair,
        SystemGroup.nails,
        SystemGroup.makeup,
        SystemGroup.beard,
      ]);

      for (final group in SystemGroup.values) {
        expect(group.isItem, !group.isStyle);
      }
    });

    test('DMT-04: all group IDs round-trip', () {
      for (final group in SystemGroup.values) {
        expect(SystemGroup.fromId(group.id), group);
      }
    });

    test('DMT-05: unknown group IDs are rejected', () {
      for (final id in ['', 'unknown', 'Clothes', ' clothes ']) {
        expect(() => SystemGroup.fromId(id), throwsStateError);
      }
    });
  });

  group('CollectionObject', () {
    test('DMT-06: default values', () {
      const value = CollectionObject(
        objectId: 1,
        group: SystemGroup.clothes,
        name: 'Shirt',
        createdAt: 1798588800000,
      );

      expect(value.status, CollectionObjectStatus.available);
      expect(value.isAvailable, isTrue);
      expect(value.isEnded, isFalse);
      expect(value.note, isNull);
      expect(value.imageRef, isNull);
      expect(value.purchaseValue, isNull);
      expect(value.purchaseCurrency, isNull);
      expect(value.purchaseDate, isNull);
    });

    test('DMT-07: copyWith preserves omitted fields', () {
      final copy = object.copyWith();

      expect(identical(copy, object), isFalse);
      expect(copy.objectId, object.objectId);
      expect(copy.group, object.group);
      expect(copy.name, object.name);
      expect(copy.note, object.note);
      expect(copy.status, object.status);
      expect(copy.imageRef, object.imageRef);
      expect(copy.createdAt, object.createdAt);
      expect(copy.purchaseValue, object.purchaseValue);
      expect(copy.purchaseCurrency, object.purchaseCurrency);
      expect(copy.purchaseDate, object.purchaseDate);
    });

    test('DMT-08: copyWith updates fields', () {
      final copy = object.copyWith(
        group: SystemGroup.accessories,
        name: 'Updated',
        note: 'Updated note',
        status: CollectionObjectStatus.ended,
        imageRef: 'new.png',
        purchaseValue: 0,
        purchaseCurrency: 'USD',
        purchaseDate: '2026-12-31',
      );

      expect(copy.group, SystemGroup.accessories);
      expect(copy.name, 'Updated');
      expect(copy.note, 'Updated note');
      expect(copy.isEnded, isTrue);
      expect(copy.isAvailable, isFalse);
      expect(copy.imageRef, 'new.png');
      expect(copy.purchaseValue, 0);
      expect(copy.purchaseCurrency, 'USD');
      expect(copy.purchaseDate, '2026-12-31');
      expect(copy.objectId, object.objectId);
      expect(copy.createdAt, object.createdAt);
    });

    test('DMT-09: explicit null clears nullable fields', () {
      final copy = object.copyWith(
        note: null,
        imageRef: null,
        purchaseValue: null,
        purchaseCurrency: null,
        purchaseDate: null,
      );

      expect(copy.note, isNull);
      expect(copy.imageRef, isNull);
      expect(copy.purchaseValue, isNull);
      expect(copy.purchaseCurrency, isNull);
      expect(copy.purchaseDate, isNull);
      expect(copy.name, object.name);
      expect(copy.objectId, object.objectId);
      expect(copy.createdAt, object.createdAt);
    });

    test('DMT-10: original object remains unchanged', () {
      object.copyWith(
        name: 'Changed',
        note: null,
        status: CollectionObjectStatus.ended,
        imageRef: null,
        purchaseValue: null,
        purchaseCurrency: null,
        purchaseDate: null,
      );

      expect(object.name, 'Blue Shirt');
      expect(object.note, 'Favorite shirt');
      expect(object.isAvailable, isTrue);
      expect(object.imageRef, 'image.png');
      expect(object.purchaseValue, 150000000);
      expect(object.purchaseCurrency, 'VND');
      expect(object.purchaseDate, '2026-12-30');
    });
  });

  group('DailyPlan', () {
    test('DMT-11: default values', () {
      const value = DailyPlan(
        planId: 1,
        planDate: '2026-12-30',
        name: 'Plan',
        createdAt: 1798588800000,
      );

      expect(value.rating, 0);
      expect(value.isRated, isFalse);
      expect(value.note, isNull);
    });

    test('DMT-12: copyWith preserves omitted fields', () {
      final copy = plan.copyWith();

      expect(identical(copy, plan), isFalse);
      expect(copy.planId, plan.planId);
      expect(copy.planDate, plan.planDate);
      expect(copy.name, plan.name);
      expect(copy.note, plan.note);
      expect(copy.rating, plan.rating);
      expect(copy.createdAt, plan.createdAt);
    });

    test('DMT-13: copyWith updates mutable fields', () {
      final copy = plan.copyWith(
        planDate: '2026-12-31',
        name: 'Updated plan',
        note: 'Updated note',
        rating: 5,
      );

      expect(copy.planDate, '2026-12-31');
      expect(copy.name, 'Updated plan');
      expect(copy.note, 'Updated note');
      expect(copy.rating, 5);
      expect(copy.isRated, isTrue);
      expect(copy.planId, plan.planId);
      expect(copy.createdAt, plan.createdAt);
    });

    test('DMT-14: clear note and remove rating', () {
      final copy = plan.copyWith(note: null, rating: 0);

      expect(copy.note, isNull);
      expect(copy.rating, 0);
      expect(copy.isRated, isFalse);
      expect(copy.planId, plan.planId);
      expect(copy.createdAt, plan.createdAt);
    });

    test('DMT-15: original plan remains unchanged', () {
      plan.copyWith(name: 'Changed', note: null, rating: 0);

      expect(plan.name, 'Daily Outfit');
      expect(plan.note, 'Office');
      expect(plan.rating, 4);
      expect(plan.isRated, isTrue);
    });
  });

  group('PlanSelection', () {
    test('DMT-16: default nullable fields', () {
      const value = PlanSelection(planId: 1, objectId: 1);

      expect(value.serviceCost, isNull);
      expect(value.serviceCurrency, isNull);
    });

    test('DMT-17: copyWith preserves omitted fields', () {
      final copy = selection.copyWith();

      expect(identical(copy, selection), isFalse);
      expect(copy.planId, selection.planId);
      expect(copy.objectId, selection.objectId);
      expect(copy.serviceCost, selection.serviceCost);
      expect(copy.serviceCurrency, selection.serviceCurrency);
    });

    test('DMT-18: copyWith updates service values', () {
      final copy = selection.copyWith(serviceCost: 0, serviceCurrency: 'USD');

      expect(copy.serviceCost, 0);
      expect(copy.serviceCurrency, 'USD');
      expect(copy.planId, selection.planId);
      expect(copy.objectId, selection.objectId);
    });

    test('DMT-19: explicit null clears service values', () {
      final copy = selection.copyWith(serviceCost: null, serviceCurrency: null);

      expect(copy.serviceCost, isNull);
      expect(copy.serviceCurrency, isNull);
      expect(copy.planId, selection.planId);
      expect(copy.objectId, selection.objectId);

      expect(selection.serviceCost, 50000000);
      expect(selection.serviceCurrency, 'VND');
    });
  });

  group('GroupConfiguration', () {
    test('DMT-20: immutable configuration updates', () {
      const original = GroupConfiguration(
        group: SystemGroup.hair,
        enabled: true,
      );

      final unchanged = original.copyWith();
      final disabled = original.copyWith(enabled: false);
      final enabled = disabled.copyWith(enabled: true);

      expect(unchanged.enabled, isTrue);
      expect(disabled.enabled, isFalse);
      expect(enabled.enabled, isTrue);

      expect(disabled.group, original.group);
      expect(enabled.group, original.group);
      expect(original.enabled, isTrue);
    });
  });
}
