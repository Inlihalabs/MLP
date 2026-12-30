import 'system_group.dart';

enum CollectionObjectStatus { available, ended }

class CollectionObject {
  static const Object _unset = Object();

  final int objectId;
  final SystemGroup group;
  final String name;
  final String? note;
  final CollectionObjectStatus status;
  final String? imageRef;

  /// UTC epoch milliseconds.
  final int createdAt;

  /// Monetary value stored as an integer scaled by 1000.
  final int? purchaseValue;

  final String? purchaseCurrency;

  /// Calendar date in YYYY-MM-DD format.
  final String? purchaseDate;

  const CollectionObject({
    required this.objectId,
    required this.group,
    required this.name,
    this.note,
    this.status = CollectionObjectStatus.available,
    this.imageRef,
    required this.createdAt,
    this.purchaseValue,
    this.purchaseCurrency,
    this.purchaseDate,
  });

  bool get isAvailable => status == CollectionObjectStatus.available;

  bool get isEnded => status == CollectionObjectStatus.ended;

  CollectionObject copyWith({
    SystemGroup? group,
    String? name,
    Object? note = _unset,
    CollectionObjectStatus? status,
    Object? imageRef = _unset,
    Object? purchaseValue = _unset,
    Object? purchaseCurrency = _unset,
    Object? purchaseDate = _unset,
  }) {
    return CollectionObject(
      objectId: objectId,
      group: group ?? this.group,
      name: name ?? this.name,
      note: identical(note, _unset) ? this.note : note as String?,
      status: status ?? this.status,
      imageRef: identical(imageRef, _unset)
          ? this.imageRef
          : imageRef as String?,
      createdAt: createdAt,
      purchaseValue: identical(purchaseValue, _unset)
          ? this.purchaseValue
          : purchaseValue as int?,
      purchaseCurrency: identical(purchaseCurrency, _unset)
          ? this.purchaseCurrency
          : purchaseCurrency as String?,
      purchaseDate: identical(purchaseDate, _unset)
          ? this.purchaseDate
          : purchaseDate as String?,
    );
  }
}
