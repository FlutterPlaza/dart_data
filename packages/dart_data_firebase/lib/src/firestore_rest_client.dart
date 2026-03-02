import 'dart:convert';

import 'package:http/http.dart' as http;

import 'firebase_config.dart';
import 'firestore_document_mapper.dart';

/// Low-level wrapper around the Firestore REST API.
class FirestoreRestClient {
  final http.Client _client;
  final FirebaseConfig _config;
  String? _authToken;

  FirestoreRestClient({
    required http.Client client,
    required FirebaseConfig config,
  }) : _client = client,
       _config = config;

  /// Set the auth token for subsequent requests.
  set authToken(String? token) => _authToken = token;

  /// Create a document in a collection.
  /// Returns the created document data (Dart map).
  Future<Map<String, dynamic>> createDocument({
    required String collection,
    required String documentId,
    required Map<String, dynamic> data,
  }) async {
    final url =
        '${_config.firestoreBaseUrl}/$collection?documentId=$documentId';
    final body = jsonEncode({
      'fields': FirestoreDocumentMapper.toFirestoreFields(data),
    });

    final response = await _client.post(
      Uri.parse(url),
      headers: _headers(),
      body: body,
    );

    if (response.statusCode == 409) {
      throw FirestoreConflictException(
        message: 'Document already exists: $collection/$documentId',
        documentId: documentId,
      );
    }
    if (response.statusCode != 200) {
      throw FirestoreException(
        statusCode: response.statusCode,
        message: 'Create failed: ${response.body}',
      );
    }

    return _parseDocument(response.body);
  }

  /// Update (patch) a document.
  /// Returns the updated document data (Dart map).
  Future<Map<String, dynamic>> updateDocument({
    required String collection,
    required String documentId,
    required Map<String, dynamic> data,
    List<String>? updateMask,
  }) async {
    var url = '${_config.firestoreBaseUrl}/$collection/$documentId';
    if (updateMask != null && updateMask.isNotEmpty) {
      final maskParams = updateMask
          .map((f) => 'updateMask.fieldPaths=$f')
          .join('&');
      url = '$url?$maskParams';
    }

    final body = jsonEncode({
      'fields': FirestoreDocumentMapper.toFirestoreFields(data),
    });

    final response = await _client.patch(
      Uri.parse(url),
      headers: _headers(),
      body: body,
    );

    if (response.statusCode != 200) {
      throw FirestoreException(
        statusCode: response.statusCode,
        message: 'Update failed: ${response.body}',
      );
    }

    return _parseDocument(response.body);
  }

  /// Delete a document.
  Future<void> deleteDocument({
    required String collection,
    required String documentId,
  }) async {
    final url = '${_config.firestoreBaseUrl}/$collection/$documentId';

    final response = await _client.delete(Uri.parse(url), headers: _headers());

    if (response.statusCode != 200 && response.statusCode != 204) {
      throw FirestoreException(
        statusCode: response.statusCode,
        message: 'Delete failed: ${response.body}',
      );
    }
  }

  /// Get a single document.
  Future<Map<String, dynamic>?> getDocument({
    required String collection,
    required String documentId,
  }) async {
    final url = '${_config.firestoreBaseUrl}/$collection/$documentId';

    final response = await _client.get(Uri.parse(url), headers: _headers());

    if (response.statusCode == 404) return null;

    if (response.statusCode != 200) {
      throw FirestoreException(
        statusCode: response.statusCode,
        message: 'Get failed: ${response.body}',
      );
    }

    return _parseDocument(response.body);
  }

  /// Run a structured query to fetch documents (used for pull).
  /// Filters on [updatedAtField] > [since].
  Future<List<Map<String, dynamic>>> runQuery({
    required String collection,
    required String updatedAtField,
    required DateTime since,
    int? limit,
  }) async {
    final url = '${_config.firestoreBaseUrl}:runQuery';

    final structuredQuery = <String, dynamic>{
      'from': [
        {'collectionId': collection},
      ],
      'where': {
        'fieldFilter': {
          'field': {'fieldPath': updatedAtField},
          'op': 'GREATER_THAN',
          'value': {'timestampValue': since.toUtc().toIso8601String()},
        },
      },
      'orderBy': [
        {
          'field': {'fieldPath': updatedAtField},
          'direction': 'ASCENDING',
        },
      ],
    };

    if (limit != null) {
      structuredQuery['limit'] = limit;
    }

    final body = jsonEncode({'structuredQuery': structuredQuery});

    final response = await _client.post(
      Uri.parse(url),
      headers: _headers(),
      body: body,
    );

    if (response.statusCode != 200) {
      throw FirestoreException(
        statusCode: response.statusCode,
        message: 'Query failed: ${response.body}',
      );
    }

    final results = jsonDecode(response.body) as List<dynamic>;
    final documents = <Map<String, dynamic>>[];

    for (final result in results) {
      final map = result as Map<String, dynamic>;
      if (map.containsKey('document')) {
        documents.add(
          _parseDocumentMap(map['document'] as Map<String, dynamic>),
        );
      }
    }

    return documents;
  }

  // ---------------------------------------------------------------------------
  // Private
  // ---------------------------------------------------------------------------

  Map<String, String> _headers() {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      ..._config.headers,
    };
    if (_authToken != null) {
      headers['Authorization'] = 'Bearer $_authToken';
    }
    return headers;
  }

  Map<String, dynamic> _parseDocument(String body) {
    final json = jsonDecode(body) as Map<String, dynamic>;
    return _parseDocumentMap(json);
  }

  Map<String, dynamic> _parseDocumentMap(Map<String, dynamic> json) {
    final fields = (json['fields'] as Map<String, dynamic>?) ?? {};
    final data = FirestoreDocumentMapper.fromFirestoreFields(fields);
    final name = json['name'] as String?;
    if (name != null) {
      data['id'] = FirestoreDocumentMapper.extractDocumentId(name);
    }
    return data;
  }
}

/// Exception thrown by Firestore REST operations.
class FirestoreException implements Exception {
  final int statusCode;
  final String message;

  const FirestoreException({required this.statusCode, required this.message});

  @override
  String toString() => 'FirestoreException($statusCode): $message';
}

/// Exception thrown when a Firestore document conflict occurs (409).
class FirestoreConflictException extends FirestoreException {
  final String documentId;

  const FirestoreConflictException({
    required super.message,
    required this.documentId,
  }) : super(statusCode: 409);
}
