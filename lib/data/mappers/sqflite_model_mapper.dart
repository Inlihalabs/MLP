import '../../models/collection_object.dart';
import '../../models/daily_plan.dart';
import '../../models/group_configuration.dart';
import '../../models/plan_selection.dart';
import '../../models/system_group.dart';
import '../database/database_schema.dart';

class SqfliteModelMapper {
  SqfliteModelMapper._();

  // --------------------------------------------------
  // Collection Object
  // --------------------------------------------------

  static Map<String, Object?> collectionToRow(CollectionObject object) {
    _validateId(object.objectId, 'object_id');

    _validateMonetary(
      object.purchaseValue,
      object.purchaseCurrency,
      'purchase_value',
    );

    return {
      'object_id': object.objectId,
      'group_id': object.group.id,
      'name': object.name,
      'note': object.note,
      'status': switch (object.status) {
        CollectionObjectStatus.available => 0,
        CollectionObjectStatus.ended => 1,
      },
      'image_ref': object.imageRef,
      'created_at': object.createdAt,
      'purchase_value': object.purchaseValue,
      'purchase_currency': object.purchaseCurrency,
      'purchase_date': object.purchaseDate,
    };
  }

  static CollectionObject collectionFromRow(Map<String, Object?> row) {
    final object = CollectionObject(
      objectId: _required<int>(row, 'object_id'),
      group: SystemGroup.fromId(_required<String>(row, 'group_id')),
      name: _required<String>(row, 'name'),
      note: _nullable<String>(row, 'note'),
      status: switch (_required<int>(row, 'status')) {
        0 => CollectionObjectStatus.available,
        1 => CollectionObjectStatus.ended,
        _ => throw StateError(
          'Invalid collection object status: '
          '${row['status']}',
        ),
      },
      imageRef: _nullable<String>(row, 'image_ref'),
      createdAt: _required<int>(row, 'created_at'),
      purchaseValue: _nullable<int>(row, 'purchase_value'),
      purchaseCurrency: _nullable<String>(row, 'purchase_currency'),
      purchaseDate: _nullable<String>(row, 'purchase_date'),
    );

    _validateId(object.objectId, 'object_id');

    _validateMonetary(
      object.purchaseValue,
      object.purchaseCurrency,
      'purchase_value',
    );

    return object;
  }

  // --------------------------------------------------
  // Daily Plan
  // --------------------------------------------------

  static Map<String, Object?> planToRow(DailyPlan plan) {
    _validateId(plan.planId, 'plan_id');
    _validateRating(plan.rating);

    return {
      'plan_id': plan.planId,
      'plan_date': plan.planDate,
      'name': plan.name,
      'note': plan.note,
      'rating': plan.rating,
      'created_at': plan.createdAt,
    };
  }

  static DailyPlan planFromRow(Map<String, Object?> row) {
    final plan = DailyPlan(
      planId: _required<int>(row, 'plan_id'),
      planDate: _required<String>(row, 'plan_date'),
      name: _required<String>(row, 'name'),
      note: _nullable<String>(row, 'note'),
      rating: _required<int>(row, 'rating'),
      createdAt: _required<int>(row, 'created_at'),
    );

    _validateId(plan.planId, 'plan_id');
    _validateRating(plan.rating);

    return plan;
  }

  // --------------------------------------------------
  // Plan Selection
  // --------------------------------------------------

  static Map<String, Object?> selectionToRow(PlanSelection selection) {
    _validateId(selection.planId, 'plan_id');
    _validateId(selection.objectId, 'object_id');

    _validateMonetary(
      selection.serviceCost,
      selection.serviceCurrency,
      'service_cost',
    );

    return {
      'plan_id': selection.planId,
      'object_id': selection.objectId,
      'service_cost': selection.serviceCost,
      'service_currency': selection.serviceCurrency,
    };
  }

  static PlanSelection selectionFromRow(Map<String, Object?> row) {
    final selection = PlanSelection(
      planId: _required<int>(row, 'plan_id'),
      objectId: _required<int>(row, 'object_id'),
      serviceCost: _nullable<int>(row, 'service_cost'),
      serviceCurrency: _nullable<String>(row, 'service_currency'),
    );

    _validateId(selection.planId, 'plan_id');
    _validateId(selection.objectId, 'object_id');

    _validateMonetary(
      selection.serviceCost,
      selection.serviceCurrency,
      'service_cost',
    );

    return selection;
  }

  // --------------------------------------------------
  // Group Configuration
  // --------------------------------------------------

  static Map<String, Object?> configurationToRow(
    GroupConfiguration configuration,
  ) {
    return {
      'group_id': configuration.group.id,
      'enabled': configuration.enabled ? 1 : 0,
    };
  }

  static GroupConfiguration configurationFromRow(Map<String, Object?> row) {
    return GroupConfiguration(
      group: SystemGroup.fromId(_required<String>(row, 'group_id')),
      enabled: switch (_required<int>(row, 'enabled')) {
        0 => false,
        1 => true,
        _ => throw StateError(
          'Invalid group configuration enabled value: '
          '${row['enabled']}',
        ),
      },
    );
  }

  // --------------------------------------------------
  // Strict Field Reading
  // --------------------------------------------------

  static T _required<T>(Map<String, Object?> row, String key) {
    if (!row.containsKey(key)) {
      throw StateError('Missing database field: $key');
    }

    final value = row[key];

    if (value is! T) {
      throw StateError(
        'Invalid database field type for $key. '
        'Expected $T, got ${value.runtimeType}.',
      );
    }

    return value;
  }

  static T? _nullable<T>(Map<String, Object?> row, String key) {
    if (!row.containsKey(key)) {
      throw StateError('Missing database field: $key');
    }

    final value = row[key];

    if (value == null) {
      return null;
    }

    if (value is! T) {
      throw StateError(
        'Invalid database field type for $key. '
        'Expected $T or null, got ${value.runtimeType}.',
      );
    }

    return value as T;
  }

  // --------------------------------------------------
  // Storage Value Validation
  // --------------------------------------------------

  static void _validateId(int id, String field) {
    if (id <= 0) {
      throw StateError('Invalid positive ID for $field.');
    }
  }

  static void _validateRating(int rating) {
    if (rating < 0 || rating > 5) {
      throw StateError('Invalid daily plan rating: $rating');
    }
  }

  static void _validateMonetary(int? value, String? currency, String field) {
    if (value == null) {
      return;
    }

    if (value < 0 || value > DatabaseSchema.maxMonetaryValue) {
      throw StateError('Monetary value out of range for $field.');
    }

    if (currency == null) {
      throw StateError('Missing currency for $field.');
    }
  }
}
