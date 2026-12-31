class PlanSelectionInput {
  const PlanSelectionInput({
    required this.objectId,
    this.serviceCost,
    this.serviceCurrency,
  });

  final int objectId;
  final int? serviceCost;
  final String? serviceCurrency;
}
