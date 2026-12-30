class DailyPlan {
  static const Object _unset = Object();

  final int planId;

  /// Calendar date in YYYY-MM-DD format.
  final String planDate;

  final String name;
  final String? note;

  /// 0 = Unrated, 1-5 = User rating.
  final int rating;

  /// UTC epoch milliseconds.
  final int createdAt;

  const DailyPlan({
    required this.planId,
    required this.planDate,
    required this.name,
    this.note,
    this.rating = 0,
    required this.createdAt,
  });

  bool get isRated => rating > 0;

  DailyPlan copyWith({
    String? planDate,
    String? name,
    Object? note = _unset,
    int? rating,
  }) {
    return DailyPlan(
      planId: planId,
      planDate: planDate ?? this.planDate,
      name: name ?? this.name,
      note: identical(note, _unset) ? this.note : note as String?,
      rating: rating ?? this.rating,
      createdAt: createdAt,
    );
  }
}
