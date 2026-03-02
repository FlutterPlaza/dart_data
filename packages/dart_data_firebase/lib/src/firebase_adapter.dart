import 'package:dart_data/dart_data.dart';
import 'package:http/http.dart' as http;

import 'firebase_auth_handler.dart';
import 'firebase_config.dart';
import 'firestore_rest_client.dart';

/// Firebase (Firestore REST API) backend adapter for dart_data.
///
/// Uses the Firestore REST API directly (no `cloud_firestore` dependency),
/// making it compatible with pure Dart (no Flutter required).
class FirebaseAdapter implements BackendAdapter {
  final http.Client _client;

  FirebaseConfig? _config;
  FirestoreRestClient? _firestoreClient;
  FirebaseAuthHandler? _authHandler;
  AuthToken? _authToken;

  /// Creates a [FirebaseAdapter].
  ///
  /// Pass a custom [client] for testing (e.g., `MockClient`).
  FirebaseAdapter({http.Client? client}) : _client = client ?? http.Client();

  /// The underlying Firestore REST client (available after [initialize]).
  FirestoreRestClient? get firestoreClient => _firestoreClient;

  @override
  Future<void> initialize(BackendConfig config) async {
    if (config is! FirebaseConfig) {
      throw ArgumentError('FirebaseAdapter requires a FirebaseConfig');
    }
    _config = config;
    _firestoreClient = FirestoreRestClient(client: _client, config: config);
    _authHandler = FirebaseAuthHandler(client: _client, config: config);
  }

  @override
  Future<List<PushResult>> push(List<SyncOperation> operations) async {
    _ensureInitialized();
    final results = <PushResult>[];

    for (final op in operations) {
      try {
        final result = await _pushOne(op);
        results.add(result);
      } catch (e) {
        results.add(
          PushResult(
            operationId: op.id,
            status: PushStatus.rejected,
            errorMessage: e.toString(),
          ),
        );
      }
    }

    return results;
  }

  @override
  Future<PullResult> pull({
    required String modelType,
    required DateTime since,
    int? limit,
  }) async {
    _ensureInitialized();
    final collection = _config!.collectionFor(modelType);

    final documents = await _firestoreClient!.runQuery(
      collection: collection,
      updatedAtField: _config!.updatedAtField,
      since: since,
      limit: limit,
    );

    final now = DateTime.now().toUtc();
    final changes = documents.map((doc) {
      final recordId = (doc['id'] ?? '').toString();
      final isDeleted = doc['deleted'] == true || doc['_deleted'] == true;

      return RemoteChange(
        modelType: modelType,
        recordId: recordId,
        type: isDeleted ? OperationType.delete : OperationType.update,
        data: doc,
        serverTimestamp: now,
      );
    }).toList();

    return PullResult(
      changes: changes,
      serverTimestamp: now,
      hasMore: limit != null && documents.length == limit,
    );
  }

  @override
  Stream<RemoteChange>? subscribe(String modelType) => null;

  @override
  Future<AuthToken> authenticate(AuthCredentials credentials) async {
    _ensureInitialized();
    final email = credentials.data['email'] as String?;
    final password = credentials.data['password'] as String?;

    if (email == null || password == null) {
      throw ArgumentError(
        'FirebaseAdapter credentials must contain email and password',
      );
    }

    _authToken = await _authHandler!.signInWithEmailPassword(
      email: email,
      password: password,
    );
    _firestoreClient!.authToken = _authToken!.accessToken;
    return _authToken!;
  }

  @override
  Future<AuthToken> refreshToken(AuthToken token) async {
    _ensureInitialized();
    _authToken = await _authHandler!.refreshToken(token);
    _firestoreClient!.authToken = _authToken!.accessToken;
    return _authToken!;
  }

  @override
  Future<void> dispose() async {
    _client.close();
  }

  // ---------------------------------------------------------------------------
  // Private
  // ---------------------------------------------------------------------------

  Future<PushResult> _pushOne(SyncOperation op) async {
    final collection = _config!.collectionFor(op.modelType);

    try {
      switch (op.type) {
        case OperationType.create:
          await _firestoreClient!.createDocument(
            collection: collection,
            documentId: op.recordId,
            data: op.payload,
          );
          return PushResult(operationId: op.id, status: PushStatus.accepted);
        case OperationType.update:
          await _firestoreClient!.updateDocument(
            collection: collection,
            documentId: op.recordId,
            data: op.payload,
          );
          return PushResult(operationId: op.id, status: PushStatus.accepted);
        case OperationType.delete:
          await _firestoreClient!.deleteDocument(
            collection: collection,
            documentId: op.recordId,
          );
          return PushResult(operationId: op.id, status: PushStatus.accepted);
      }
    } on FirestoreConflictException catch (e) {
      // On conflict, fetch server version for resolution.
      final serverDoc = await _firestoreClient!.getDocument(
        collection: collection,
        documentId: op.recordId,
      );
      return PushResult(
        operationId: op.id,
        status: PushStatus.conflicted,
        serverVersion: serverDoc,
        errorMessage: e.message,
      );
    }
  }

  void _ensureInitialized() {
    if (_config == null || _firestoreClient == null) {
      throw StateError(
        'FirebaseAdapter has not been initialized. '
        'Call initialize() first.',
      );
    }
  }
}
