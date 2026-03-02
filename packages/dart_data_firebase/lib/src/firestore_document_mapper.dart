/// Maps between Dart maps and Firestore's typed-value document format.
///
/// Firestore REST API represents values as:
/// ```json
/// {"stringValue": "hello"}
/// {"integerValue": "42"}
/// {"booleanValue": true}
/// {"doubleValue": 3.14}
/// {"nullValue": null}
/// {"timestampValue": "2024-01-01T00:00:00Z"}
/// {"mapValue": {"fields": {...}}}
/// {"arrayValue": {"values": [...]}}
/// ```
class FirestoreDocumentMapper {
  /// Convert a Dart map to Firestore document fields format.
  static Map<String, dynamic> toFirestoreFields(Map<String, dynamic> data) {
    final fields = <String, dynamic>{};
    for (final entry in data.entries) {
      fields[entry.key] = _toFirestoreValue(entry.value);
    }
    return fields;
  }

  /// Convert Firestore document fields back to a plain Dart map.
  static Map<String, dynamic> fromFirestoreFields(Map<String, dynamic> fields) {
    final data = <String, dynamic>{};
    for (final entry in fields.entries) {
      data[entry.key] = _fromFirestoreValue(
        entry.value as Map<String, dynamic>,
      );
    }
    return data;
  }

  /// Convert a single Dart value to its Firestore typed-value representation.
  static Map<String, dynamic> _toFirestoreValue(dynamic value) {
    if (value == null) {
      return {'nullValue': null};
    } else if (value is bool) {
      return {'booleanValue': value};
    } else if (value is int) {
      return {'integerValue': value.toString()};
    } else if (value is double) {
      return {'doubleValue': value};
    } else if (value is String) {
      return {'stringValue': value};
    } else if (value is DateTime) {
      return {'timestampValue': value.toUtc().toIso8601String()};
    } else if (value is List) {
      return {
        'arrayValue': {
          'values': value.map((e) => _toFirestoreValue(e)).toList(),
        },
      };
    } else if (value is Map) {
      return {
        'mapValue': {
          'fields': toFirestoreFields(Map<String, dynamic>.from(value)),
        },
      };
    } else {
      return {'stringValue': value.toString()};
    }
  }

  /// Convert a Firestore typed-value back to its Dart representation.
  static dynamic _fromFirestoreValue(Map<String, dynamic> firestoreValue) {
    if (firestoreValue.containsKey('nullValue')) {
      return null;
    } else if (firestoreValue.containsKey('booleanValue')) {
      return firestoreValue['booleanValue'] as bool;
    } else if (firestoreValue.containsKey('integerValue')) {
      final v = firestoreValue['integerValue'];
      return v is int ? v : int.parse(v as String);
    } else if (firestoreValue.containsKey('doubleValue')) {
      final v = firestoreValue['doubleValue'];
      return v is double ? v : (v as num).toDouble();
    } else if (firestoreValue.containsKey('stringValue')) {
      return firestoreValue['stringValue'] as String;
    } else if (firestoreValue.containsKey('timestampValue')) {
      return DateTime.parse(firestoreValue['timestampValue'] as String);
    } else if (firestoreValue.containsKey('arrayValue')) {
      final arrayValue = firestoreValue['arrayValue'] as Map<String, dynamic>;
      final values = (arrayValue['values'] as List<dynamic>?) ?? [];
      return values
          .map((v) => _fromFirestoreValue(v as Map<String, dynamic>))
          .toList();
    } else if (firestoreValue.containsKey('mapValue')) {
      final mapValue = firestoreValue['mapValue'] as Map<String, dynamic>;
      final fields = (mapValue['fields'] as Map<String, dynamic>?) ?? {};
      return fromFirestoreFields(fields);
    }
    return null;
  }

  /// Extract a document ID from a Firestore document name path.
  /// E.g., `projects/my-proj/databases/(default)/documents/todos/abc` → `abc`
  static String extractDocumentId(String documentName) {
    return documentName.split('/').last;
  }
}
