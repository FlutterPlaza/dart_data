import 'package:dart_data/dart_data.dart';

/// Configuration for the Firebase (Firestore REST API) adapter.
class FirebaseConfig extends BackendConfig {
  /// Google Cloud project ID (e.g., `my-project-123`).
  final String projectId;

  /// Firebase Web API key.
  final String apiKey;

  /// Maps model type names to Firestore collection IDs.
  /// If not specified, the model type name lowercased + 's' is used.
  final Map<String, String> collectionMapping;

  /// The document field used for incremental pull filtering.
  final String updatedAtField;

  const FirebaseConfig({
    required this.projectId,
    required this.apiKey,
    this.collectionMapping = const {},
    this.updatedAtField = 'updatedAt',
    super.headers = const {},
    super.timeout = const Duration(seconds: 30),
  });

  /// Firestore REST API base URL.
  String get firestoreBaseUrl =>
      'https://firestore.googleapis.com/v1/projects/$projectId/databases/(default)/documents';

  /// Firebase Auth identity toolkit URL.
  String get authUrl => 'https://identitytoolkit.googleapis.com/v1/accounts';

  /// Firebase secure token URL for refreshing tokens.
  String get tokenRefreshUrl => 'https://securetoken.googleapis.com/v1/token';

  /// Get the Firestore collection name for a model type.
  String collectionFor(String modelType) {
    return collectionMapping[modelType] ?? '${modelType.toLowerCase()}s';
  }
}
