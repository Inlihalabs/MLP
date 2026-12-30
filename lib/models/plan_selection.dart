class PlanSelection {
  static const Object _unset = Object();

  final int planId;
  final int objectId;

  /// Monetary value stored as an integer scaled by 1000.
  final int? serviceCost;

  final String? serviceCurrency;

  const PlanSelection({
    required this.planId,
    required this.objectId,
    this.serviceCost,
    this.serviceCurrency,
  });

  PlanSelection copyWith({
    Object? serviceCost = _unset,
    Object? serviceCurrency = _unset,
  }) {
    return PlanSelection(
      planId: planId,
      objectId: objectId,
      serviceCost: identical(serviceCost, _unset)
          ? this.serviceCost
          : serviceCost as int?,
      serviceCurrency: identical(serviceCurrency, _unset)
          ? this.serviceCurrency
          : serviceCurrency as String?,
    );
  }
}
