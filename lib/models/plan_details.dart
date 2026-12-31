import 'daily_plan.dart';
import 'plan_selection.dart';

class PlanDetails {
  PlanDetails({required this.plan, required List<PlanSelection> selections})
    : selections = List<PlanSelection>.unmodifiable(selections);

  final DailyPlan plan;
  final List<PlanSelection> selections;
}
