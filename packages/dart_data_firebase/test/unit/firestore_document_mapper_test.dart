import 'package:dart_data_firebase/src/firestore_document_mapper.dart';
import 'package:test/test.dart';

void main() {
  group('FirestoreDocumentMapper', () {
    group('toFirestoreFields / fromFirestoreFields', () {
      test('round-trips string values', () {
        final fields = FirestoreDocumentMapper.toFirestoreFields({
          'name': 'Alice',
        });
        expect(fields['name'], {'stringValue': 'Alice'});

        final data = FirestoreDocumentMapper.fromFirestoreFields(fields);
        expect(data['name'], 'Alice');
      });

      test('round-trips integer values', () {
        final fields = FirestoreDocumentMapper.toFirestoreFields({'count': 42});
        expect(fields['count'], {'integerValue': '42'});

        final data = FirestoreDocumentMapper.fromFirestoreFields(fields);
        expect(data['count'], 42);
      });

      test('round-trips boolean values', () {
        final fields = FirestoreDocumentMapper.toFirestoreFields({
          'active': true,
        });
        expect(fields['active'], {'booleanValue': true});

        final data = FirestoreDocumentMapper.fromFirestoreFields(fields);
        expect(data['active'], true);
      });

      test('round-trips double values', () {
        final fields = FirestoreDocumentMapper.toFirestoreFields({
          'score': 3.14,
        });
        expect(fields['score'], {'doubleValue': 3.14});

        final data = FirestoreDocumentMapper.fromFirestoreFields(fields);
        expect(data['score'], 3.14);
      });

      test('round-trips null values', () {
        final fields = FirestoreDocumentMapper.toFirestoreFields({
          'nothing': null,
        });
        expect(fields['nothing'], {'nullValue': null});

        final data = FirestoreDocumentMapper.fromFirestoreFields(fields);
        expect(data['nothing'], isNull);
      });

      test('round-trips nested maps', () {
        final fields = FirestoreDocumentMapper.toFirestoreFields({
          'address': {'city': 'NYC', 'zip': 10001},
        });

        expect(fields['address'], {
          'mapValue': {
            'fields': {
              'city': {'stringValue': 'NYC'},
              'zip': {'integerValue': '10001'},
            },
          },
        });

        final data = FirestoreDocumentMapper.fromFirestoreFields(fields);
        expect(data['address'], {'city': 'NYC', 'zip': 10001});
      });

      test('round-trips arrays', () {
        final fields = FirestoreDocumentMapper.toFirestoreFields({
          'tags': ['a', 'b'],
        });

        expect(fields['tags'], {
          'arrayValue': {
            'values': [
              {'stringValue': 'a'},
              {'stringValue': 'b'},
            ],
          },
        });

        final data = FirestoreDocumentMapper.fromFirestoreFields(fields);
        expect(data['tags'], ['a', 'b']);
      });

      test('round-trips DateTime as timestampValue', () {
        final dt = DateTime.utc(2024, 6, 15, 12, 30);
        final fields = FirestoreDocumentMapper.toFirestoreFields({
          'created': dt,
        });
        expect(fields['created'], {
          'timestampValue': '2024-06-15T12:30:00.000Z',
        });

        final data = FirestoreDocumentMapper.fromFirestoreFields(fields);
        expect(data['created'], dt);
      });
    });

    group('extractDocumentId', () {
      test('extracts ID from full document path', () {
        final id = FirestoreDocumentMapper.extractDocumentId(
          'projects/my-proj/databases/(default)/documents/todos/abc-123',
        );
        expect(id, 'abc-123');
      });
    });
  });
}
