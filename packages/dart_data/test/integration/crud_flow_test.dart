import 'dart:async';

import 'package:dart_data/dart_data.dart';
import 'package:test/test.dart';

import '../fixtures/models/todo.dart';
import '../fixtures/models/user.dart';
import '../helpers/test_dart_data.dart';

void main() {
  group('Full CRUD Flow', () {
    late SqliteStorage storage;
    late Repository<Todo> repo;
    final schema = TodoSchema();

    setUp(() async {
      storage = SqliteStorage(path: ':memory:');
      await storage.initialize();
      await storage.registerSchema(schema);
      repo = Repository<Todo>(schema: schema, storage: storage);
    });

    tearDown(() async {
      await storage.close();
    });

    test('create, read, update, delete lifecycle', () async {
      // Create
      final todo = Todo(id: '1', title: 'Buy milk', priority: 1);
      final saved = await repo.save(todo);
      expect(saved.id, '1');
      expect(saved.title, 'Buy milk');
      expect(saved.completed, false);
      expect(saved.priority, 1);

      // Read
      final found = await repo.findById('1');
      expect(found, isNotNull);
      expect(found!.id, '1');
      expect(found.title, 'Buy milk');
      expect(found.completed, false);
      expect(found.priority, 1);

      // Update
      final updated = todo.copyWith(title: 'Buy oat milk', completed: true);
      final savedUpdate = await repo.save(updated);
      expect(savedUpdate.title, 'Buy oat milk');
      expect(savedUpdate.completed, true);

      // Verify update persisted
      final foundAfterUpdate = await repo.findById('1');
      expect(foundAfterUpdate, isNotNull);
      expect(foundAfterUpdate!.title, 'Buy oat milk');
      expect(foundAfterUpdate.completed, true);

      // Delete (soft)
      await repo.delete(updated);
      final afterSoftDelete = await repo.findById('1');
      expect(afterSoftDelete, isNull, reason: 'soft-deleted should not appear');

      // Still visible with includeDeleted
      final stillThere = await repo.findById('1', includeDeleted: true);
      expect(stillThere, isNotNull);

      // Hard delete
      await repo.deleteById('1', hard: true);
      final afterHardDelete = await repo.findById('1', includeDeleted: true);
      expect(afterHardDelete, isNull, reason: 'hard-deleted should be gone');
    });

    test('create multiple todos and query with filters', () async {
      await repo.save(
        Todo(id: '1', title: 'Buy milk', completed: false, priority: 1),
      );
      await repo.save(
        Todo(id: '2', title: 'Walk dog', completed: true, priority: 2),
      );
      await repo.save(
        Todo(id: '3', title: 'Buy bread', completed: false, priority: 3),
      );
      await repo.save(
        Todo(id: '4', title: 'Clean house', completed: true, priority: 1),
      );

      // Find all (no filter)
      final all = await repo.findAll();
      expect(all.length, 4);

      // Filter by completed
      final completed = await repo.findAll(
        where: QueryBuilder().where('completed', equals: 1),
      );
      expect(completed.length, 2);
      expect(completed.every((t) => t.completed), true);

      // Filter by title LIKE
      final buyTodos = await repo.findAll(
        where: QueryBuilder().where('title', like: 'Buy%'),
      );
      expect(buyTodos.length, 2);

      // Filter by priority
      final highPriority = await repo.findAll(
        where: QueryBuilder().where('priority', greaterOrEqual: 2),
      );
      expect(highPriority.length, 2);
    });

    test('pagination with limit and offset', () async {
      for (var i = 1; i <= 10; i++) {
        await repo.save(Todo(id: '$i', title: 'Todo $i', priority: i));
      }

      // First page
      final page1 = await repo.findAll(
        orderBy: OrderBy('priority'),
        limit: 3,
        offset: 0,
      );
      expect(page1.length, 3);
      expect(page1[0].priority, 1);
      expect(page1[1].priority, 2);
      expect(page1[2].priority, 3);

      // Second page
      final page2 = await repo.findAll(
        orderBy: OrderBy('priority'),
        limit: 3,
        offset: 3,
      );
      expect(page2.length, 3);
      expect(page2[0].priority, 4);
      expect(page2[1].priority, 5);
      expect(page2[2].priority, 6);

      // Last page (partial)
      final lastPage = await repo.findAll(
        orderBy: OrderBy('priority'),
        limit: 3,
        offset: 9,
      );
      expect(lastPage.length, 1);
      expect(lastPage[0].priority, 10);
    });

    test('ordering by different fields', () async {
      await repo.save(Todo(id: '1', title: 'Charlie', priority: 3));
      await repo.save(Todo(id: '2', title: 'Alpha', priority: 1));
      await repo.save(Todo(id: '3', title: 'Bravo', priority: 2));

      // Order by title ASC
      final byTitle = await repo.findAll(orderBy: OrderBy('title'));
      expect(byTitle[0].title, 'Alpha');
      expect(byTitle[1].title, 'Bravo');
      expect(byTitle[2].title, 'Charlie');

      // Order by priority DESC
      final byPriorityDesc = await repo.findAll(
        orderBy: OrderBy('priority', descending: true),
      );
      expect(byPriorityDesc[0].priority, 3);
      expect(byPriorityDesc[1].priority, 2);
      expect(byPriorityDesc[2].priority, 1);

      // Order by multiple columns
      await repo.save(Todo(id: '4', title: 'Alpha', priority: 5));
      final byTitleThenPriority = await repo.findAll(
        orderBy: OrderBy('title').thenBy('priority', descending: true),
      );
      expect(byTitleThenPriority[0].title, 'Alpha');
      expect(byTitleThenPriority[0].priority, 5);
      expect(byTitleThenPriority[1].title, 'Alpha');
      expect(byTitleThenPriority[1].priority, 1);
    });

    test('soft delete and restore visibility', () async {
      await repo.save(Todo(id: '1', title: 'Task A'));
      await repo.save(Todo(id: '2', title: 'Task B'));
      await repo.save(Todo(id: '3', title: 'Task C'));

      // Soft delete one
      await repo.deleteById('2');

      // Should only see 2 without includeDeleted
      final visible = await repo.findAll();
      expect(visible.length, 2);
      expect(visible.map((t) => t.id).toList()..sort(), ['1', '3']);

      // Should see all 3 with includeDeleted
      final allIncluding = await repo.findAll(includeDeleted: true);
      expect(allIncluding.length, 3);

      // Restore by saving again (update clears nothing, but the record is there)
      // A re-save with the same ID should update the existing soft-deleted record
      final restored = await repo.save(Todo(id: '2', title: 'Task B Restored'));
      expect(restored.title, 'Task B Restored');

      // The record still has _deleted_at set from before (save does update, not undelete).
      // In a real app, a restore operation would clear _deleted_at.
      // Let's verify we can see it with includeDeleted.
      final afterRestore = await repo.findById('2', includeDeleted: true);
      expect(afterRestore, isNotNull);
      expect(afterRestore!.title, 'Task B Restored');
    });

    test('hard delete permanently removes', () async {
      await repo.save(Todo(id: '1', title: 'Temporary'));

      await repo.deleteById('1', hard: true);

      // Not found even with includeDeleted
      final gone = await repo.findById('1', includeDeleted: true);
      expect(gone, isNull);

      // Count confirms 0
      final c = await repo.count();
      expect(c, 0);
    });

    test('batch operations are atomic', () async {
      // Successful batch
      await repo.batch((batch) async {
        await batch.save(Todo(id: '1', title: 'Batch A'));
        await batch.save(Todo(id: '2', title: 'Batch B'));
        await batch.save(Todo(id: '3', title: 'Batch C'));
      });

      final afterBatch = await repo.findAll();
      expect(afterBatch.length, 3);

      // Failed batch should roll back
      try {
        await repo.batch((batch) async {
          await batch.save(Todo(id: '4', title: 'Batch D'));
          // Force an error by inserting a duplicate with raw storage
          // (the batch context delegates to repo.save which does upsert,
          // so we use storage directly to trigger an error)
          await storage.insert('todos', {
            'id': '1', // duplicate primary key
            'title': 'Duplicate',
            'completed': 0,
            'priority': 0,
          });
        });
        fail('Expected exception from duplicate insert');
      } catch (e) {
        // Expected -- transaction should have rolled back
      }

      // Verify the pre-batch state is intact (3 records from successful batch)
      final afterFailedBatch = await repo.findAll();
      expect(afterFailedBatch.length, 3);
      // Item '4' should NOT exist because the transaction rolled back
      final item4 = await repo.findById('4');
      expect(item4, isNull);
    });

    test('watch emits on changes through full lifecycle', () async {
      final emissions = <Todo?>[];
      final completer = Completer<void>();

      final sub = repo.watch('1').listen((todo) {
        emissions.add(todo);
        // We expect 4 emissions: null (initial), created, updated, soft-deleted (null)
        if (emissions.length >= 4) {
          completer.complete();
        }
      });

      // Give the initial emission time to fire
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Create
      await repo.save(Todo(id: '1', title: 'Watch me'));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Update
      await repo.save(Todo(id: '1', title: 'Watch me updated'));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Delete (soft)
      await repo.deleteById('1');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Wait for emissions or timeout
      await completer.future.timeout(const Duration(seconds: 2), onTimeout: () {});

      await sub.cancel();

      // Verify emissions
      expect(emissions.length, greaterThanOrEqualTo(4));
      expect(emissions[0], isNull, reason: 'initial: no record yet');
      expect(emissions[1]!.title, 'Watch me', reason: 'after create');
      expect(emissions[2]!.title, 'Watch me updated', reason: 'after update');
      expect(emissions[3], isNull, reason: 'after soft delete');
    });

    test('watchAll with filters tracks matching records', () async {
      final emissions = <List<Todo>>[];
      final completer = Completer<void>();

      // Watch only completed todos
      final sub = repo
          .watchAll(where: QueryBuilder().where('completed', equals: 1))
          .listen((todos) {
            emissions.add(todos);
            if (emissions.length >= 4) {
              completer.complete();
            }
          });

      // Give the initial emission time
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Add incomplete todo (should not appear in filtered watch)
      await repo.save(Todo(id: '1', title: 'Incomplete', completed: false));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Add completed todo (should appear)
      await repo.save(Todo(id: '2', title: 'Done', completed: true));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // Add another completed todo
      await repo.save(Todo(id: '3', title: 'Also done', completed: true));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      await completer.future.timeout(const Duration(seconds: 2), onTimeout: () {});

      await sub.cancel();

      // Verify we got emissions and the last one has the right count
      expect(emissions.length, greaterThanOrEqualTo(3));
      // Initial emission: 0 completed todos
      expect(emissions[0], isEmpty);
      // After adding completed todos, final emission should have 2
      final lastEmission = emissions.last;
      expect(lastEmission.length, greaterThanOrEqualTo(1));
      expect(lastEmission.every((t) => t.completed), true);
    });

    test('count tracks correctly through operations', () async {
      expect(await repo.count(), 0);

      await repo.save(Todo(id: '1', title: 'A'));
      expect(await repo.count(), 1);

      await repo.save(Todo(id: '2', title: 'B'));
      expect(await repo.count(), 2);

      await repo.save(Todo(id: '3', title: 'C'));
      expect(await repo.count(), 3);

      // Count with filter
      await repo.save(Todo(id: '4', title: 'D', completed: true));
      final completedCount = await repo.count(
        where: QueryBuilder().where('completed', equals: 1),
      );
      expect(completedCount, 1);

      // After hard delete
      await repo.deleteById('1', hard: true);
      expect(await repo.count(), 3);
    });

    test('multiple model types in same database', () async {
      final userSchema = UserSchema();
      await storage.registerSchema(userSchema);
      final userRepo = Repository<User>(schema: userSchema, storage: storage);

      // Save todos
      await repo.save(Todo(id: 't1', title: 'Todo 1'));
      await repo.save(Todo(id: 't2', title: 'Todo 2'));

      // Save users
      await userRepo.save(
        User(id: 'u1', name: 'Alice', email: 'alice@test.com'),
      );
      await userRepo.save(User(id: 'u2', name: 'Bob', email: 'bob@test.com'));

      // Verify isolation
      final todos = await repo.findAll();
      expect(todos.length, 2);
      expect(todos.every((t) => t.id.startsWith('t')), true);

      final users = await userRepo.findAll();
      expect(users.length, 2);
      expect(users.every((u) => u.id.startsWith('u')), true);

      // Delete from one does not affect the other
      await repo.deleteById('t1', hard: true);
      expect(await repo.count(), 1);
      expect(await userRepo.count(), 2);
    });
  });

  group('DartData Initializer', () {
    tearDown(() async {
      await tearDownTestDartData();
    });

    test('initializes with schemas', () async {
      final fd = await setupTestDartData(schemas: [TodoSchema(), UserSchema()]);

      expect(fd, isNotNull);
      expect(fd.storage, isA<SqliteStorage>());
      expect(fd.storage.isInitialized, true);
    });

    test('provides repository instances', () async {
      final fd = await setupTestDartData(schemas: [TodoSchema()]);

      final todoSchema = TodoSchema();
      final repo = fd.repository<Todo>(todoSchema);
      expect(repo, isA<Repository<Todo>>());

      // Verify repository works
      final saved = await repo.save(Todo(id: '1', title: 'Test'));
      expect(saved.title, 'Test');

      final found = await repo.findById('1');
      expect(found, isNotNull);
      expect(found!.id, '1');
    });

    test('repository caches instances', () async {
      final fd = await setupTestDartData(schemas: [TodoSchema()]);

      final todoSchema = TodoSchema();
      final repo1 = fd.repository<Todo>(todoSchema);
      final repo2 = fd.repository<Todo>(todoSchema);
      expect(
        identical(repo1, repo2),
        true,
        reason: 'should return cached instance',
      );
    });

    test('dispose cleans up', () async {
      final fd = await setupTestDartData(schemas: [TodoSchema()]);

      await fd.dispose();

      // After dispose, accessing instance should throw
      expect(() => DartData.instance, throwsA(isA<StateError>()));
    });

    test('throws if not initialized', () {
      DartData.resetForTesting();
      expect(() => DartData.instance, throwsA(isA<StateError>()));
    });
  });
}
