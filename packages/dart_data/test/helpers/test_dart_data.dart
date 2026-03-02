import 'package:dart_data/dart_data.dart';

/// Helper for setting up dart_data in tests.
/// Creates an in-memory database with the specified schemas.
Future<DartData> setupTestDartData({
  List<ModelSchema<dynamic>>? schemas,
}) async {
  DartData.resetForTesting();
  return DartData.initialize(
    storage: SqliteStorage(path: ':memory:'),
    schemas: schemas,
  );
}

/// Tear down dart_data after tests.
Future<void> tearDownTestDartData() async {
  try {
    await DartData.instance.dispose();
  } catch (_) {
    // Already disposed or not initialized
  }
  DartData.resetForTesting();
}
