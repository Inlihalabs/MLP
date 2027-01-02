import 'package:flutter/foundation.dart';

import '../core/time/reference_date_provider.dart';
import '../core/validation/domain_validation.dart';
import '../data/repositories/group_configuration_repository.dart';
import '../models/group_configuration.dart';
import '../models/system_group.dart';

/// Indicates that a group mutation has already committed,
/// but the runtime configuration snapshot could not be refreshed.
///
/// The committed mutation must not be repeated automatically.
class GroupConfigurationRefreshException implements Exception {
  const GroupConfigurationRefreshException({
    required this.cause,
    required this.stackTrace,
  });

  final Object cause;
  final StackTrace stackTrace;

  @override
  String toString() {
    return 'Group configuration mutation committed, '
        'but snapshot refresh failed: $cause';
  }
}

/// Runtime state owner for group configuration.
///
/// Business rules and database transactions remain the
/// responsibility of GroupConfigurationRepository.
class GroupConfigurationState extends ChangeNotifier {
  GroupConfigurationState({
    required this._repository,
    required this._referenceDateProvider,
    required List<GroupConfiguration> initialConfigurations,
  }) : _configurations = List.unmodifiable(initialConfigurations);

  final GroupConfigurationRepository _repository;

  final ReferenceDateProvider _referenceDateProvider;

  List<GroupConfiguration> _configurations;

  bool _isSynchronized = true;

  bool _disposed = false;

  int _pendingOperations = 0;

  Future<void>? _operationQueue;

  // --------------------------------------------------
  // Public state
  // --------------------------------------------------

  List<GroupConfiguration> get configurations => _configurations;

  List<SystemGroup> get enabledGroups {
    return List.unmodifiable(
      _configurations
          .where((configuration) => configuration.enabled)
          .map((configuration) => configuration.group),
    );
  }

  List<SystemGroup> get disabledGroups {
    return List.unmodifiable(
      _configurations
          .where((configuration) => !configuration.enabled)
          .map((configuration) => configuration.group),
    );
  }

  int get enabledCount {
    return _configurations
        .where((configuration) => configuration.enabled)
        .length;
  }

  bool get isSynchronized => _isSynchronized;

  bool get isBusy => _pendingOperations > 0;

  bool get canMutate => !_disposed && _isSynchronized && !isBusy;

  bool isGroupEnabled(SystemGroup group) {
    return _configurations
        .singleWhere((configuration) => configuration.group == group)
        .enabled;
  }

  // --------------------------------------------------
  // Public mutation APIs
  // --------------------------------------------------

  Future<void> enableGroup(SystemGroup group) {
    return _enqueue(() => _mutateGroup(group: group, enabled: true));
  }

  Future<void> disableGroup(SystemGroup group) {
    return _enqueue(() => _mutateGroup(group: group, enabled: false));
  }

  Future<void> retrySynchronization() {
    return _enqueue(_synchronize);
  }

  // --------------------------------------------------
  // Group mutation
  // --------------------------------------------------

  Future<void> _mutateGroup({
    required SystemGroup group,
    required bool enabled,
  }) async {
    _ensureNotDisposed();
    _ensureSynchronized();

    // Evaluate no-op against the latest synchronized
    // snapshot when the operation reaches execution.
    if (isGroupEnabled(group) == enabled) {
      return;
    }

    if (enabled) {
      await _repository.enableGroup(group);
    } else {
      final referenceDate = await _referenceDateProvider();

      _ensureNotDisposed();

      DomainValidation.validateCalendarDate(referenceDate);

      await _repository.disableGroup(
        group: group,
        referenceDate: referenceDate,
      );
    }

    // The repository transaction has committed.
    if (_disposed) {
      return;
    }

    try {
      final configurations = await _repository.getAllConfigurations();

      if (_disposed) {
        return;
      }

      _configurations = List.unmodifiable(configurations);

      _isSynchronized = true;

      notifyListeners();
    } catch (error, stackTrace) {
      if (!_disposed) {
        _isSynchronized = false;

        notifyListeners();
      }

      throw GroupConfigurationRefreshException(
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  // --------------------------------------------------
  // Snapshot synchronization
  // --------------------------------------------------

  Future<void> _synchronize() async {
    _ensureNotDisposed();

    if (_isSynchronized) {
      return;
    }

    final configurations = await _repository.getAllConfigurations();

    if (_disposed) {
      return;
    }

    _configurations = List.unmodifiable(configurations);

    _isSynchronized = true;

    notifyListeners();
  }

  // --------------------------------------------------
  // Operation coordination
  // --------------------------------------------------

  Future<void> _enqueue(Future<void> Function() execute) async {
    _ensureNotDisposed();

    final previousOperation = _operationQueue;

    _pendingOperations++;

    final operation = previousOperation == null
        ? Future<void>.microtask(execute)
        : previousOperation.then((_) => execute());

    final trackedOperation = operation.whenComplete(() {
      _pendingOperations--;

      if (!_disposed && !isBusy) {
        notifyListeners();
      }
    });

    final queueTail = _continueAfter(trackedOperation);

    _operationQueue = queueTail;

    if (_pendingOperations == 1) {
      notifyListeners();
    }

    try {
      await trackedOperation;
    } finally {
      if (identical(_operationQueue, queueTail)) {
        _operationQueue = null;
      }
    }
  }

  static Future<void> _continueAfter(Future<void> operation) {
    return operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {},
    );
  }

  // --------------------------------------------------
  // State protection
  // --------------------------------------------------

  void _ensureNotDisposed() {
    if (_disposed) {
      throw StateError('GroupConfigurationState has been disposed.');
    }
  }

  void _ensureSynchronized() {
    if (!_isSynchronized) {
      throw StateError(
        'Group configuration snapshot is stale. '
        'Synchronization is required before mutation.',
      );
    }
  }

  // --------------------------------------------------
  // Lifecycle
  // --------------------------------------------------

  @override
  void dispose() {
    _disposed = true;

    super.dispose();
  }
}
