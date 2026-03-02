import 'repository.dart';

/// Context for batch (transactional) operations.
///
/// All operations performed through a [BatchContext] share a single
/// database transaction, ensuring atomicity. If any operation fails,
/// all changes are rolled back.
///
/// Usage:
/// ```dart
/// await repository.batch((batch) async {
///   await batch.save(todo1);
///   await batch.save(todo2);
///   await batch.deleteById('old-id');
/// });
/// ```
class BatchContext<T> {
  final Repository<T> _repository;

  BatchContext(this._repository);

  /// Save a record within the batch transaction.
  Future<T> save(T model) => _repository.save(model);

  /// Delete a record within the batch transaction.
  Future<void> delete(T model, {bool hard = false}) =>
      _repository.delete(model, hard: hard);

  /// Delete a record by ID within the batch transaction.
  Future<void> deleteById(String id, {bool hard = false}) =>
      _repository.deleteById(id, hard: hard);
}
