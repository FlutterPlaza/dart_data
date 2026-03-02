import 'dart:async';

import 'package:dart_data/src/model/field_types.dart';
import 'package:dart_data/src/model/sync_model_base.dart';
import 'package:dart_data/src/repository/repository.dart';
import 'package:dart_data/src/storage/storage_engine.dart';
import 'package:test/test.dart';

// ---------------------------------------------------------------------------
// Test model
// ---------------------------------------------------------------------------

class TestTodo {
  final String id;
  final String title;
  final bool completed;
  final int priority;

  TestTodo({
    required this.id,
    required this.title,
    this.completed = false,
    this.priority = 0,
  });

  TestTodo copyWith({
    String? id,
    String? title,
    bool? completed,
    int? priority,
  }) => TestTodo(
    id: id ?? this.id,
    title: title ?? this.title,
    completed: completed ?? this.completed,
    priority: priority ?? this.priority,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TestTodo &&
          id == other.id &&
          title == other.title &&
          completed == other.completed &&
          priority == other.priority;

  @override
  int get hashCode => Object.hash(id, title, completed, priority);

  @override
  String toString() =>
      'TestTodo(id: $id, title: $title, completed: $completed, priority: $priority)';
}

// ---------------------------------------------------------------------------
// Test schema
// ---------------------------------------------------------------------------

class TestTodoSchema extends ModelSchema<TestTodo> {
  @override
  String get modelName => 'TestTodo';

  @override
  String get tableName => 'todos';

  @override
  List<ColumnDefinition> get columns => [
    const ColumnDefinition(
      name: 'id',
      dartName: 'id',
      sqliteType: SqliteType.text,
      isPrimaryKey: true,
    ),
    const ColumnDefinition(
      name: 'title',
      dartName: 'title',
      sqliteType: SqliteType.text,
    ),
    const ColumnDefinition(
      name: 'completed',
      dartName: 'completed',
      sqliteType: SqliteType.integer,
    ),
    const ColumnDefinition(
      name: 'priority',
      dartName: 'priority',
      sqliteType: SqliteType.integer,
    ),
  ];

  @override
  List<IndexDefinition> get indexes => [];

  @override
  TestTodo fromJson(Map<String, dynamic> json) => TestTodo(
    id: json['id'] as String,
    title: json['title'] as String,
    completed: json['completed'] == 1 || json['completed'] == true,
    priority: json['priority'] as int? ?? 0,
  );

  @override
  Map<String, dynamic> toJson(TestTodo model) => {
    'id': model.id,
    'title': model.title,
    'completed': model.completed ? 1 : 0,
    'priority': model.priority,
  };

  @override
  String getId(TestTodo model) => model.id;
}

// ---------------------------------------------------------------------------
// In-memory mock StorageEngine
// ---------------------------------------------------------------------------

class MockStorageEngine implements StorageEngine {
  /// tableName -> { id -> row }
  final Map<String, Map<String, Map<String, dynamic>>> _tables = {};

  /// tableName -> list of single-record watch controllers
  final Map<String, Map<String, StreamController<Map<String, dynamic>?>>>
  _watchControllers = {};

  /// tableName -> list of watchAll controllers
  final Map<String, List<_WatchAllEntry>> _watchAllControllers = {};

  bool _initialized = false;
  // ignore: unused_field
  bool _inTransaction = false;

  @override
  bool get isInitialized => _initialized;

  @override
  Future<void> initialize() async {
    _initialized = true;
  }

  @override
  Future<void> registerSchema(ModelSchema<dynamic> schema) async {
    _tables.putIfAbsent(schema.tableName, () => {});
  }

  @override
  Future<Map<String, dynamic>> insert(
    String tableName,
    Map<String, dynamic> data,
  ) async {
    _ensureTable(tableName);
    final id = data['id'] as String;
    final row = Map<String, dynamic>.from(data);
    _tables[tableName]![id] = row;
    _notifyWatchers(tableName, id);
    _notifyWatchAll(tableName);
    return Map<String, dynamic>.from(row);
  }

  @override
  Future<Map<String, dynamic>> update(
    String tableName,
    String id,
    Map<String, dynamic> data,
  ) async {
    _ensureTable(tableName);
    final row = Map<String, dynamic>.from(data);
    _tables[tableName]![id] = row;
    _notifyWatchers(tableName, id);
    _notifyWatchAll(tableName);
    return Map<String, dynamic>.from(row);
  }

  @override
  Future<void> delete(String tableName, String id, {bool hard = false}) async {
    _ensureTable(tableName);
    if (hard) {
      _tables[tableName]!.remove(id);
    } else {
      final existing = _tables[tableName]![id];
      if (existing != null) {
        existing['deleted_at'] = DateTime.now().toIso8601String();
      }
    }
    _notifyWatchers(tableName, id);
    _notifyWatchAll(tableName);
  }

  @override
  Future<Map<String, dynamic>?> findById(
    String tableName,
    String id, {
    bool includeDeleted = false,
  }) async {
    _ensureTable(tableName);
    final row = _tables[tableName]![id];
    if (row == null) return null;
    if (!includeDeleted && row['deleted_at'] != null) return null;
    return Map<String, dynamic>.from(row);
  }

  @override
  Future<List<Map<String, dynamic>>> findAll(
    String tableName, {
    String? where,
    List<dynamic>? whereArgs,
    String? orderBy,
    int? limit,
    int? offset,
    bool includeDeleted = false,
  }) async {
    _ensureTable(tableName);
    var rows = _tables[tableName]!.values.toList();

    // Filter soft-deleted
    if (!includeDeleted) {
      rows = rows.where((r) => r['deleted_at'] == null).toList();
    }

    // Apply simple WHERE filtering (supports basic "column = ?" patterns)
    if (where != null && whereArgs != null) {
      rows = _applyWhere(rows, where, whereArgs);
    }

    // Apply ordering
    if (orderBy != null) {
      rows = _applyOrderBy(rows, orderBy);
    }

    // Apply offset
    if (offset != null && offset > 0) {
      rows = rows.skip(offset).toList();
    }

    // Apply limit
    if (limit != null) {
      rows = rows.take(limit).toList();
    }

    return rows.map((r) => Map<String, dynamic>.from(r)).toList();
  }

  @override
  Future<int> count(
    String tableName, {
    String? where,
    List<dynamic>? whereArgs,
  }) async {
    _ensureTable(tableName);
    var rows = _tables[tableName]!.values
        .where((r) => r['deleted_at'] == null)
        .toList();
    if (where != null && whereArgs != null) {
      rows = _applyWhere(rows, where, whereArgs);
    }
    return rows.length;
  }

  @override
  Future<T> transaction<T>(Future<T> Function() action) async {
    _inTransaction = true;
    try {
      final result = await action();
      return result;
    } finally {
      _inTransaction = false;
    }
  }

  @override
  Stream<Map<String, dynamic>?> watch(String tableName, String id) {
    _ensureTable(tableName);
    _watchControllers.putIfAbsent(tableName, () => {});

    // ignore: close_sinks
    final controller = StreamController<Map<String, dynamic>?>.broadcast();
    _watchControllers[tableName]![id] = controller;

    // Emit current value on listen
    controller.onListen = () {
      final row = _tables[tableName]?[id];
      if (row != null && row['deleted_at'] == null) {
        controller.add(Map<String, dynamic>.from(row));
      } else {
        controller.add(null);
      }
    };

    return controller.stream;
  }

  @override
  Stream<List<Map<String, dynamic>>> watchAll(
    String tableName, {
    String? where,
    List<dynamic>? whereArgs,
    String? orderBy,
    int? limit,
    int? offset,
    bool includeDeleted = false,
  }) {
    _ensureTable(tableName);
    _watchAllControllers.putIfAbsent(tableName, () => []);

    // ignore: close_sinks
    final controller = StreamController<List<Map<String, dynamic>>>.broadcast();

    final entry = _WatchAllEntry(
      controller: controller,
      where: where,
      whereArgs: whereArgs,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
      includeDeleted: includeDeleted,
    );
    _watchAllControllers[tableName]!.add(entry);

    // Emit current matching set on listen
    controller.onListen = () {
      _emitWatchAll(tableName, entry);
    };

    controller.onCancel = () {
      _watchAllControllers[tableName]?.remove(entry);
    };

    return controller.stream;
  }

  @override
  Future<void> clearTable(String tableName) async {
    _tables[tableName]?.clear();
  }

  @override
  Future<void> clearAll() async {
    for (final table in _tables.values) {
      table.clear();
    }
  }

  @override
  Future<void> close() async {
    for (final controllers in _watchControllers.values) {
      for (final c in controllers.values) {
        await c.close();
      }
    }
    _watchControllers.clear();
    for (final entries in _watchAllControllers.values) {
      for (final e in entries) {
        await e.controller.close();
      }
    }
    _watchAllControllers.clear();
  }

  // ---- Internal helpers ----

  void _ensureTable(String tableName) {
    _tables.putIfAbsent(tableName, () => {});
  }

  void _notifyWatchers(String tableName, String id) {
    // ignore: close_sinks
    final controller = _watchControllers[tableName]?[id];
    if (controller != null && !controller.isClosed) {
      final row = _tables[tableName]?[id];
      if (row != null && row['deleted_at'] == null) {
        controller.add(Map<String, dynamic>.from(row));
      } else {
        controller.add(null);
      }
    }
  }

  void _notifyWatchAll(String tableName) {
    final entries = _watchAllControllers[tableName];
    if (entries == null) return;
    for (final entry in entries) {
      _emitWatchAll(tableName, entry);
    }
  }

  void _emitWatchAll(String tableName, _WatchAllEntry entry) {
    var rows = _tables[tableName]!.values.toList();
    if (!entry.includeDeleted) {
      rows = rows.where((r) => r['deleted_at'] == null).toList();
    }
    if (entry.where != null && entry.whereArgs != null) {
      rows = _applyWhere(rows, entry.where!, entry.whereArgs!);
    }
    if (entry.orderBy != null) {
      rows = _applyOrderBy(rows, entry.orderBy!);
    }
    if (entry.offset != null && entry.offset! > 0) {
      rows = rows.skip(entry.offset!).toList();
    }
    if (entry.limit != null) {
      rows = rows.take(entry.limit!).toList();
    }
    if (!entry.controller.isClosed) {
      entry.controller.add(
        rows.map((r) => Map<String, dynamic>.from(r)).toList(),
      );
    }
  }

  /// Simple WHERE clause evaluator supporting "col = ?" and "col > ?" etc.
  /// Handles AND-connected conditions.
  List<Map<String, dynamic>> _applyWhere(
    List<Map<String, dynamic>> rows,
    String where,
    List<dynamic> whereArgs,
  ) {
    // Split on AND (simple implementation for testing)
    final conditions = where.split(' AND ');
    const argIndex = 0;

    return rows.where((row) {
      var localArgIndex = argIndex;
      // Reset for each row evaluation
      localArgIndex = argIndex;
      var matches = true;

      for (final condition in conditions) {
        final trimmed = condition.trim();

        if (trimmed.contains(' = ?')) {
          final col = trimmed.split(' = ?')[0].trim();
          final val = whereArgs[localArgIndex++];
          if (row[col] != val) {
            matches = false;
            break;
          }
        } else if (trimmed.contains(' > ?')) {
          final col = trimmed.split(' > ?')[0].trim();
          final val = whereArgs[localArgIndex++];
          if ((row[col] as num) <= (val as num)) {
            matches = false;
            break;
          }
        } else if (trimmed.contains(' < ?')) {
          final col = trimmed.split(' < ?')[0].trim();
          final val = whereArgs[localArgIndex++];
          if ((row[col] as num) >= (val as num)) {
            matches = false;
            break;
          }
        } else if (trimmed.contains(' >= ?')) {
          final col = trimmed.split(' >= ?')[0].trim();
          final val = whereArgs[localArgIndex++];
          if ((row[col] as num) < (val as num)) {
            matches = false;
            break;
          }
        } else if (trimmed.contains(' <= ?')) {
          final col = trimmed.split(' <= ?')[0].trim();
          final val = whereArgs[localArgIndex++];
          if ((row[col] as num) > (val as num)) {
            matches = false;
            break;
          }
        } else if (trimmed.contains(' LIKE ?')) {
          final col = trimmed.split(' LIKE ?')[0].trim();
          final pattern = whereArgs[localArgIndex++] as String;
          final value = row[col] as String? ?? '';
          // Very simple LIKE: only handle %text% patterns
          final stripped = pattern.replaceAll('%', '');
          if (!value.contains(stripped)) {
            matches = false;
            break;
          }
        }
      }

      return matches;
    }).toList();
  }

  /// Simple ORDER BY evaluator supporting "col ASC" and "col DESC".
  List<Map<String, dynamic>> _applyOrderBy(
    List<Map<String, dynamic>> rows,
    String orderBy,
  ) {
    final clauses = orderBy.split(', ');
    final sorted = List<Map<String, dynamic>>.from(rows);
    sorted.sort((a, b) {
      for (final clause in clauses) {
        final parts = clause.trim().split(' ');
        final col = parts[0];
        final desc = parts.length > 1 && parts[1] == 'DESC';
        final aVal = a[col];
        final bVal = b[col];
        int cmp;
        if (aVal is num && bVal is num) {
          cmp = aVal.compareTo(bVal);
        } else {
          cmp = aVal.toString().compareTo(bVal.toString());
        }
        if (desc) cmp = -cmp;
        if (cmp != 0) return cmp;
      }
      return 0;
    });
    return sorted;
  }
}

class _WatchAllEntry {
  final StreamController<List<Map<String, dynamic>>> controller;
  final String? where;
  final List<dynamic>? whereArgs;
  final String? orderBy;
  final int? limit;
  final int? offset;
  final bool includeDeleted;

  _WatchAllEntry({
    required this.controller,
    this.where,
    this.whereArgs,
    this.orderBy,
    this.limit,
    this.offset,
    this.includeDeleted = false,
  });
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  late MockStorageEngine storage;
  late TestTodoSchema schema;
  late Repository<TestTodo> repository;

  setUp(() async {
    storage = MockStorageEngine();
    schema = TestTodoSchema();
    await storage.initialize();
    await storage.registerSchema(schema);
    repository = Repository<TestTodo>(schema: schema, storage: storage);
  });

  tearDown(() async {
    await storage.close();
  });

  group('save()', () {
    test('inserts new record when ID does not exist', () async {
      final todo = TestTodo(id: 'todo-1', title: 'Buy milk');
      final saved = await repository.save(todo);

      expect(saved.id, 'todo-1');
      expect(saved.title, 'Buy milk');
      expect(saved.completed, false);
      expect(saved.priority, 0);

      // Verify it was stored
      final found = await repository.findById('todo-1');
      expect(found, isNotNull);
      expect(found!.title, 'Buy milk');
    });

    test('updates existing record when ID exists', () async {
      final todo = TestTodo(id: 'todo-1', title: 'Buy milk');
      await repository.save(todo);

      final updated = todo.copyWith(title: 'Buy almond milk', completed: true);
      final saved = await repository.save(updated);

      expect(saved.id, 'todo-1');
      expect(saved.title, 'Buy almond milk');
      expect(saved.completed, true);

      // Only one record should exist
      final all = await repository.findAll();
      expect(all.length, 1);
    });

    test('returns the saved record with all fields', () async {
      final todo = TestTodo(
        id: 'todo-1',
        title: 'Buy milk',
        completed: true,
        priority: 5,
      );
      final saved = await repository.save(todo);

      expect(saved.id, 'todo-1');
      expect(saved.title, 'Buy milk');
      expect(saved.completed, true);
      expect(saved.priority, 5);
    });

    test('auto-generates ID when model has empty ID', () async {
      final todo = TestTodo(id: '', title: 'No ID todo');
      final saved = await repository.save(todo);

      expect(saved.id, isNotEmpty);
      expect(saved.id.length, greaterThan(0));
      expect(saved.title, 'No ID todo');

      // Should be retrievable by the generated ID
      final found = await repository.findById(saved.id);
      expect(found, isNotNull);
      expect(found!.title, 'No ID todo');
    });

    test('notifies watchers on insert', () async {
      final events = <TestTodo?>[];
      repository.watch('todo-1').listen((t) => events.add(t));

      // Allow the stream to set up and emit initial value
      await Future<void>.delayed(Duration.zero);
      events.clear(); // Clear initial null emission

      final todo = TestTodo(id: 'todo-1', title: 'Buy milk');
      await repository.save(todo);

      // Allow async notification to propagate
      await Future<void>.delayed(Duration.zero);

      expect(events, isNotEmpty);
      expect(events.last?.title, 'Buy milk');
    });
  });

  group('findById()', () {
    test('returns record when it exists', () async {
      await repository.save(TestTodo(id: 'todo-1', title: 'Buy milk'));

      final found = await repository.findById('todo-1');
      expect(found, isNotNull);
      expect(found!.id, 'todo-1');
      expect(found.title, 'Buy milk');
    });

    test('returns null when not found', () async {
      final found = await repository.findById('nonexistent');
      expect(found, isNull);
    });

    test('returns soft-deleted records when includeDeleted is true', () async {
      await repository.save(TestTodo(id: 'todo-1', title: 'Buy milk'));
      await repository.deleteById('todo-1');

      final found = await repository.findById('todo-1', includeDeleted: true);
      expect(found, isNotNull);
      expect(found!.title, 'Buy milk');
    });

    test('does not return soft-deleted records by default', () async {
      await repository.save(TestTodo(id: 'todo-1', title: 'Buy milk'));
      await repository.deleteById('todo-1');

      final found = await repository.findById('todo-1');
      expect(found, isNull);
    });
  });

  group('findAll()', () {
    setUp(() async {
      await repository.save(TestTodo(id: 't1', title: 'Alpha', priority: 1));
      await repository.save(TestTodo(id: 't2', title: 'Beta', priority: 3));
      await repository.save(TestTodo(id: 't3', title: 'Gamma', priority: 2));
      await repository.save(
        TestTodo(id: 't4', title: 'Delta', priority: 3, completed: true),
      );
    });

    test('returns all records when no filter', () async {
      final all = await repository.findAll();
      expect(all.length, 4);
    });

    test('filters by single condition', () async {
      final results = await repository.findAll(
        where: QueryBuilder().where('priority', equals: 3),
      );
      expect(results.length, 2);
      expect(results.every((t) => t.priority == 3), isTrue);
    });

    test('filters by AND conditions', () async {
      final results = await repository.findAll(
        where: QueryBuilder()
            .where('priority', equals: 3)
            .and()
            .where('completed', equals: 1),
      );
      expect(results.length, 1);
      expect(results.first.id, 't4');
    });

    test('orders by single field ascending', () async {
      final results = await repository.findAll(orderBy: OrderBy('priority'));
      expect(results.map((t) => t.priority).toList(), [1, 2, 3, 3]);
    });

    test('orders by single field descending', () async {
      final results = await repository.findAll(
        orderBy: OrderBy('priority', descending: true),
      );
      expect(results.first.priority, 3);
      expect(results.last.priority, 1);
    });

    test('limits results', () async {
      final results = await repository.findAll(
        orderBy: OrderBy('priority'),
        limit: 2,
      );
      expect(results.length, 2);
    });

    test('offsets results', () async {
      final results = await repository.findAll(
        orderBy: OrderBy('priority'),
        limit: 2,
        offset: 2,
      );
      expect(results.length, 2);
      // After sorting by priority ASC: [1, 2, 3, 3] -> offset 2 gives [3, 3]
      expect(results.every((t) => t.priority == 3), isTrue);
    });
  });

  group('delete()', () {
    test('soft-deletes by default', () async {
      final todo = TestTodo(id: 'todo-1', title: 'Buy milk');
      await repository.save(todo);
      await repository.delete(todo);

      // Not found by default
      final found = await repository.findById('todo-1');
      expect(found, isNull);

      // Found when including deleted
      final foundDeleted = await repository.findById(
        'todo-1',
        includeDeleted: true,
      );
      expect(foundDeleted, isNotNull);
    });

    test('hard-deletes when specified', () async {
      final todo = TestTodo(id: 'todo-1', title: 'Buy milk');
      await repository.save(todo);
      await repository.delete(todo, hard: true);

      // Not found at all
      final found = await repository.findById('todo-1', includeDeleted: true);
      expect(found, isNull);
    });

    test('deleteById soft-deletes by default', () async {
      await repository.save(TestTodo(id: 'todo-1', title: 'Buy milk'));
      await repository.deleteById('todo-1');

      expect(await repository.findById('todo-1'), isNull);
      expect(
        await repository.findById('todo-1', includeDeleted: true),
        isNotNull,
      );
    });

    test('deleteById hard-deletes when specified', () async {
      await repository.save(TestTodo(id: 'todo-1', title: 'Buy milk'));
      await repository.deleteById('todo-1', hard: true);

      expect(await repository.findById('todo-1', includeDeleted: true), isNull);
    });
  });

  group('batch()', () {
    test('executes all operations atomically', () async {
      await repository.batch((batch) async {
        await batch.save(TestTodo(id: 't1', title: 'First'));
        await batch.save(TestTodo(id: 't2', title: 'Second'));
        await batch.save(TestTodo(id: 't3', title: 'Third'));
      });

      final all = await repository.findAll();
      expect(all.length, 3);
    });

    test('supports mixed save and delete operations', () async {
      await repository.save(TestTodo(id: 't1', title: 'To delete'));

      await repository.batch((batch) async {
        await batch.deleteById('t1', hard: true);
        await batch.save(TestTodo(id: 't2', title: 'New one'));
      });

      expect(await repository.findById('t1', includeDeleted: true), isNull);
      expect(await repository.findById('t2'), isNotNull);
    });
  });

  group('watch()', () {
    test('emits current value immediately', () async {
      await repository.save(TestTodo(id: 'todo-1', title: 'Buy milk'));

      final stream = repository.watch('todo-1');
      final first = await stream.first;

      expect(first, isNotNull);
      expect(first!.title, 'Buy milk');
    });

    test('emits null for nonexistent record', () async {
      final stream = repository.watch('nonexistent');
      final first = await stream.first;

      expect(first, isNull);
    });

    test('emits on local update', () async {
      await repository.save(TestTodo(id: 'todo-1', title: 'Buy milk'));

      final events = <TestTodo?>[];
      final sub = repository.watch('todo-1').listen((t) => events.add(t));

      // Wait for initial value
      await Future<void>.delayed(Duration.zero);

      // Update
      await repository.save(TestTodo(id: 'todo-1', title: 'Buy almond milk'));
      await Future<void>.delayed(Duration.zero);

      expect(events.length, greaterThanOrEqualTo(2));
      expect(events.last!.title, 'Buy almond milk');

      await sub.cancel();
    });

    test('emits null on delete', () async {
      await repository.save(TestTodo(id: 'todo-1', title: 'Buy milk'));

      final events = <TestTodo?>[];
      final sub = repository.watch('todo-1').listen((t) => events.add(t));

      await Future<void>.delayed(Duration.zero);

      await repository.deleteById('todo-1');
      await Future<void>.delayed(Duration.zero);

      expect(events.last, isNull);

      await sub.cancel();
    });
  });

  group('watchAll()', () {
    test('emits matching records immediately', () async {
      await repository.save(TestTodo(id: 't1', title: 'First'));
      await repository.save(TestTodo(id: 't2', title: 'Second'));

      final stream = repository.watchAll();
      final first = await stream.first;

      expect(first.length, 2);
    });

    test('re-emits when new matching record added', () async {
      await repository.save(TestTodo(id: 't1', title: 'First'));

      final events = <List<TestTodo>>[];
      final sub = repository.watchAll().listen((list) => events.add(list));

      await Future<void>.delayed(Duration.zero);

      await repository.save(TestTodo(id: 't2', title: 'Second'));
      await Future<void>.delayed(Duration.zero);

      expect(events.last.length, 2);

      await sub.cancel();
    });

    test('re-emits when matching record updated', () async {
      await repository.save(TestTodo(id: 't1', title: 'First'));

      final events = <List<TestTodo>>[];
      final sub = repository.watchAll().listen((list) => events.add(list));

      await Future<void>.delayed(Duration.zero);

      await repository.save(TestTodo(id: 't1', title: 'First Updated'));
      await Future<void>.delayed(Duration.zero);

      expect(events.last.length, 1);
      expect(events.last.first.title, 'First Updated');

      await sub.cancel();
    });
  });

  group('count()', () {
    test('counts all records', () async {
      await repository.save(TestTodo(id: 't1', title: 'First'));
      await repository.save(TestTodo(id: 't2', title: 'Second'));
      await repository.save(TestTodo(id: 't3', title: 'Third'));

      final total = await repository.count();
      expect(total, 3);
    });

    test('counts with filter', () async {
      await repository.save(TestTodo(id: 't1', title: 'A', priority: 1));
      await repository.save(TestTodo(id: 't2', title: 'B', priority: 3));
      await repository.save(TestTodo(id: 't3', title: 'C', priority: 3));

      final count = await repository.count(
        where: QueryBuilder().where('priority', equals: 3),
      );
      expect(count, 2);
    });

    test('excludes soft-deleted records', () async {
      await repository.save(TestTodo(id: 't1', title: 'A'));
      await repository.save(TestTodo(id: 't2', title: 'B'));
      await repository.deleteById('t1');

      final count = await repository.count();
      expect(count, 1);
    });
  });
}
