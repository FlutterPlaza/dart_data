import 'package:dart_data/dart_data.dart';
import 'package:dart_data_supabase/dart_data_supabase.dart';
import 'package:test/test.dart';

void main() {
  group('SupabaseRealtimeHandler (mapping logic)', () {
    test('SupabaseConfig tableFor uses mapping', () {
      const config = SupabaseConfig(
        supabaseUrl: 'https://x.supabase.co',
        supabaseAnonKey: 'key',
        tableMapping: {'Todo': 'my_tasks'},
      );
      expect(config.tableFor('Todo'), 'my_tasks');
    });

    test('SupabaseConfig tableFor defaults to lowercase + s', () {
      const config = SupabaseConfig(
        supabaseUrl: 'https://x.supabase.co',
        supabaseAnonKey: 'key',
      );
      expect(config.tableFor('Todo'), 'todos');
      expect(config.tableFor('User'), 'users');
    });

    test('SupabaseConfig modifiedAtColumn defaults to updated_at', () {
      const config = SupabaseConfig(
        supabaseUrl: 'https://x.supabase.co',
        supabaseAnonKey: 'key',
      );
      expect(config.modifiedAtColumn, 'updated_at');
    });

    test('SupabaseConfig primaryKeyColumn defaults to id', () {
      const config = SupabaseConfig(
        supabaseUrl: 'https://x.supabase.co',
        supabaseAnonKey: 'key',
      );
      expect(config.primaryKeyColumn, 'id');
    });

    test('RemoteChange correctly models all operation types', () {
      final now = DateTime.now().toUtc();

      final insert = RemoteChange(
        modelType: 'Todo',
        recordId: 'r1',
        type: OperationType.create,
        data: {'id': 'r1', 'title': 'New'},
        serverTimestamp: now,
      );
      expect(insert.type, OperationType.create);

      final update = RemoteChange(
        modelType: 'Todo',
        recordId: 'r2',
        type: OperationType.update,
        data: {'id': 'r2', 'title': 'Updated'},
        serverTimestamp: now,
        changedFields: {'title'},
      );
      expect(update.changedFields, {'title'});

      final delete = RemoteChange(
        modelType: 'Todo',
        recordId: 'r3',
        type: OperationType.delete,
        data: {'id': 'r3'},
        serverTimestamp: now,
      );
      expect(delete.type, OperationType.delete);
    });
  });
}
