# dart_data: Offline-First Sync Engine for Flutter
## + native_bridge: Universal Native Package Binding Generator

---

# PART 1: dart_data

## Vision

`dart_data` is a zero-boilerplate, offline-first data persistence and sync framework for Flutter — the SwiftData + CloudKit equivalent. A developer should be able to define a model, annotate it, and get local persistence + cloud sync + conflict resolution with **near-zero configuration**.

```dart
// This is the dream API:
@SyncModel()
class Todo {
  final String title;
  final bool completed;
  final DateTime? dueDate;
  
  Todo({required this.title, this.completed = false, this.dueDate});
}

// In main.dart — that's it:
await DartData.initialize(
  backend: SupabaseBackend(url: '...', anonKey: '...'),
  models: [TodoSchema],
);
```

---

## Architecture Overview

```
┌─────────────────────────────────────────────────────────┐
│                     Flutter App (UI)                     │
├─────────────────────────────────────────────────────────┤
│                  dart_data Public API                  │
│   Repository<T>  ·  Query<T>  ·  Watch<T>  ·  Sync      │
├──────────────┬──────────────────────┬───────────────────┤
│  Model Layer │   Sync Engine        │  Conflict Resolver │
│  (codegen)   │   (queue + stream)   │  (strategies)      │
├──────────────┼──────────────────────┼───────────────────┤
│         Local Storage (Drift/SQLite)                     │
├─────────────────────────────────────────────────────────┤
│         Backend Adapters (pluggable)                     │
│   Supabase · Firebase · REST · GraphQL · Custom          │
└─────────────────────────────────────────────────────────┘
```

### Core Layers

| Layer | Responsibility |
|---|---|
| **Model Layer** | `@SyncModel()` annotation + `build_runner` codegen for schema, serialization, migration helpers |
| **Repository Layer** | CRUD operations, reactive streams (watch), query builder |
| **Sync Engine** | Change tracking, operation queue, push/pull orchestration, retry with backoff |
| **Conflict Resolver** | Pluggable strategies: LWW, server-wins, client-wins, field-merge, CRDT, manual |
| **Backend Adapter** | Pluggable interface for any remote data source |
| **Storage Engine** | Drift (SQLite) as default, with migration support and encryption option |

---

## Package Structure

```
dart_data/                        # Mono-repo
├── packages/
│   ├── dart_data/                # Core package
│   │   ├── lib/
│   │   │   ├── src/
│   │   │   │   ├── model/
│   │   │   │   │   ├── annotations.dart          # @SyncModel, @SyncField, @SyncIgnore, @SyncIndex
│   │   │   │   │   ├── sync_model_base.dart       # Base mixin for generated models
│   │   │   │   │   ├── field_types.dart           # Supported field type registry
│   │   │   │   │   └── relationships.dart         # @HasMany, @BelongsTo, @HasOne
│   │   │   │   ├── repository/
│   │   │   │   │   ├── repository.dart            # Repository<T> — main CRUD interface
│   │   │   │   │   ├── query.dart                 # Type-safe query builder
│   │   │   │   │   ├── watcher.dart               # Reactive watch streams
│   │   │   │   │   └── batch.dart                 # Batch operations
│   │   │   │   ├── sync/
│   │   │   │   │   ├── sync_engine.dart           # Core sync orchestrator
│   │   │   │   │   ├── change_tracker.dart         # Tracks local mutations
│   │   │   │   │   ├── operation_queue.dart        # Persistent queue (survives restarts)
│   │   │   │   │   ├── sync_status.dart           # SyncStatus enum + notifier
│   │   │   │   │   ├── sync_policy.dart           # When/how to sync (connectivity, timer, manual)
│   │   │   │   │   └── clock.dart                 # Hybrid Logical Clock (HLC) for ordering
│   │   │   │   ├── conflict/
│   │   │   │   │   ├── conflict_resolver.dart      # Abstract ConflictResolver
│   │   │   │   │   ├── strategies/
│   │   │   │   │   │   ├── last_write_wins.dart
│   │   │   │   │   │   ├── server_wins.dart
│   │   │   │   │   │   ├── client_wins.dart
│   │   │   │   │   │   ├── field_level_merge.dart  # Per-field merge (like Realm)
│   │   │   │   │   │   ├── three_way_merge.dart    # Base → client vs server diff
│   │   │   │   │   │   └── manual.dart            # Surface to user via callback
│   │   │   │   │   └── conflict_log.dart          # Audit trail of resolved conflicts
│   │   │   │   ├── storage/
│   │   │   │   │   ├── storage_engine.dart         # Abstract storage interface
│   │   │   │   │   ├── drift_storage.dart          # Default Drift/SQLite implementation
│   │   │   │   │   ├── migration_engine.dart       # Auto-migration between schema versions
│   │   │   │   │   └── encryption.dart            # Optional SQLCipher encryption
│   │   │   │   ├── backend/
│   │   │   │   │   ├── backend_adapter.dart        # Abstract adapter interface
│   │   │   │   │   ├── sync_protocol.dart          # Push/pull contract
│   │   │   │   │   └── auth_provider.dart          # JWT / token management
│   │   │   │   ├── connectivity/
│   │   │   │   │   ├── connectivity_monitor.dart   # Network state tracking
│   │   │   │   │   └── sync_scheduler.dart         # Smart sync scheduling
│   │   │   │   └── dart_data.dart              # Main entry point / initializer
│   │   │   └── dart_data.dart                  # Public API barrel file
│   │   ├── test/                                  # SEE TEST PLAN BELOW
│   │   └── pubspec.yaml
│   │
│   ├── dart_data_generator/      # build_runner codegen
│   │   ├── lib/
│   │   │   ├── src/
│   │   │   │   ├── model_generator.dart           # Generates schema, toJson, fromJson
│   │   │   │   ├── repository_generator.dart      # Generates typed repositories
│   │   │   │   ├── migration_generator.dart       # Generates migration diffs
│   │   │   │   ├── schema_collector.dart          # Collects all @SyncModel classes
│   │   │   │   └── type_mapper.dart               # Dart types → SQLite types → JSON types
│   │   │   └── builder.dart                       # build_runner entry point
│   │   └── pubspec.yaml
│   │
│   ├── dart_data_rest/           # REST backend adapter ✅
│   │   ├── lib/src/
│   │   │   ├── rest_adapter.dart                  # RestAdapter implements BackendAdapter (http.Client)
│   │   │   ├── rest_config.dart                   # RestConfig, RestEndpointConfig
│   │   │   ├── rest_endpoint_mapper.dart           # Model type → URL pattern mapping
│   │   │   ├── rest_response_parser.dart           # HTTP status → PushResult/PullResult
│   │   │   └── rest_pagination.dart               # OffsetLimitPagination, CursorPagination
│   │   ├── test/unit/                             # 47 tests
│   │   └── pubspec.yaml
│   │
│   ├── dart_data_firebase/       # Firebase (Firestore REST API) adapter ✅
│   │   ├── lib/src/
│   │   │   ├── firebase_adapter.dart              # FirebaseAdapter implements BackendAdapter
│   │   │   ├── firebase_config.dart               # FirebaseConfig (projectId, apiKey, etc.)
│   │   │   ├── firestore_rest_client.dart         # Low-level Firestore REST wrapper (CRUD + :runQuery)
│   │   │   ├── firestore_document_mapper.dart     # Dart maps ↔ Firestore typed-value format
│   │   │   └── firebase_auth_handler.dart         # Firebase Auth REST (identitytoolkit, securetoken)
│   │   ├── test/unit/                             # 35 tests
│   │   └── pubspec.yaml
│   │
│   ├── dart_data_supabase/       # Supabase backend adapter ✅
│   │   ├── lib/src/
│   │   │   ├── supabase_adapter.dart              # SupabaseAdapter (thin delegation to 4 handlers)
│   │   │   ├── supabase_config.dart               # SupabaseConfig (url, anonKey, tableMapping)
│   │   │   ├── supabase_push_handler.dart         # PostgREST insert/update/delete, 23505 conflict
│   │   │   ├── supabase_pull_handler.dart         # Query with gt(modifiedAtColumn, since)
│   │   │   ├── supabase_realtime_handler.dart     # Realtime channel → Stream<RemoteChange>
│   │   │   └── supabase_auth_handler.dart         # GoTrue signInWithPassword / refreshSession
│   │   ├── test/unit/                             # 26 tests
│   │   └── pubspec.yaml
│   │
│   └── dart_data_devtools/       # DevTools extension
│       ├── lib/src/
│       │   ├── sync_inspector.dart                # View sync queue, conflicts, status
│       │   ├── data_browser.dart                  # Browse local DB contents
│       │   └── conflict_viewer.dart               # Inspect conflict resolution history
│       └── pubspec.yaml
│
├── example/                         # Example todo app
├── docs/                            # Documentation site
├── melos.yaml                       # Monorepo management
└── README.md
```

---

## Data Model & Annotations

```dart
import 'package:dart_data/dart_data.dart';

@SyncModel(
  tableName: 'todos',          // optional, defaults to snake_case of class name
  conflictStrategy: ConflictStrategy.fieldLevelMerge,  // per-model override
  syncPolicy: SyncPolicy.auto, // auto | manual | periodicMinutes(5)
)
class Todo {
  @SyncId()                     // Auto-generated UUID, or use server-assigned
  final String id;
  
  @SyncField(index: true)       // Creates SQLite index
  final String title;
  
  @SyncField()
  final bool completed;
  
  @SyncField(nullable: true)
  final DateTime? dueDate;
  
  @SyncIgnore()                 // Not synced, local-only
  final bool isExpanded;
  
  @BelongsTo()                  // Foreign key to User
  final String userId;
  
  @HasMany()                    // Reverse relationship
  final List<Tag> tags;
  
  @SyncField(conflictStrategy: ConflictStrategy.serverWins)  // Per-field override
  final int priority;
  
  Todo({
    required this.id,
    required this.title,
    this.completed = false,
    this.dueDate,
    this.isExpanded = false,
    required this.userId,
    this.tags = const [],
    this.priority = 0,
  });
}
```

### Generated Code (via build_runner)

Running `dart run build_runner build` generates:

- `todo.g.dart` — `TodoSchema`, `TodoCompanion`, `toJson()`, `fromJson()`, typed columns
- `todo.repository.g.dart` — `TodoRepository extends Repository<Todo>`
- `dart_data_registry.g.dart` — registers all models with the sync engine
- `migrations/` — auto-diffed migration files when schema changes

---

## Public API Design

### Initialization

```dart
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  
  await DartData.initialize(
    backend: SupabaseBackend(
      url: 'https://xxx.supabase.co',
      anonKey: 'your-anon-key',
    ),
    defaultConflictStrategy: ConflictStrategy.lastWriteWins,
    defaultSyncPolicy: SyncPolicy.auto,
    encryptionKey: null,  // optional SQLCipher key
    logLevel: LogLevel.debug,
  );
  
  runApp(MyApp());
}
```

### Repository CRUD

```dart
final todos = DartData.repository<Todo>();

// Create
final todo = await todos.save(Todo(title: 'Buy milk', userId: currentUser.id));

// Read (single)
final todo = await todos.findById('abc-123');

// Read (query)
final pending = await todos.findAll(
  where: (t) => t.completed.equals(false) & t.userId.equals(currentUser.id),
  orderBy: (t) => t.dueDate.asc(),
  limit: 20,
);

// Update
final updated = await todos.save(todo.copyWith(completed: true));

// Delete
await todos.delete(todo);

// Batch
await todos.batch((b) {
  b.save(todo1);
  b.save(todo2);
  b.delete(todo3);
});
```

### Reactive Watching

```dart
// Watch a single record (rebuilds on any change, including sync)
final stream = todos.watch('abc-123');

// Watch a query
final stream = todos.watchAll(
  where: (t) => t.completed.equals(false),
);

// In a widget (with provider/riverpod integration)
@override
Widget build(BuildContext context) {
  return DartDataBuilder<List<Todo>>(
    query: (todos) => todos.watchAll(
      where: (t) => t.completed.equals(false),
    ),
    builder: (context, data, syncStatus) {
      // syncStatus tells you if data is syncing, synced, or has conflicts
      return ListView.builder(
        itemCount: data.length,
        itemBuilder: (_, i) => TodoTile(data[i]),
      );
    },
  );
}
```

### Sync Control

```dart
// Manual sync trigger
await DartData.sync();

// Sync a specific model type
await DartData.sync<Todo>();

// Listen to sync status
DartData.syncStatus.listen((status) {
  // status.state: syncing, synced, error, offline
  // status.pendingOperations: 3
  // status.lastSyncedAt: DateTime
  // status.conflicts: [ConflictRecord]
});

// Pause/resume sync
DartData.pauseSync();
DartData.resumeSync();

// Clear all local data and re-sync from server
await DartData.resetAndResync();
```

### Conflict Resolution (Manual)

```dart
await DartData.initialize(
  // ...
  onConflict: (conflict) async {
    // conflict.localVersion: Todo
    // conflict.serverVersion: Todo
    // conflict.baseVersion: Todo (last synced state)
    // conflict.fields: ['title', 'priority'] — which fields differ
    
    // Return which version to keep, or a merged version
    return ConflictResolution.merge(
      conflict.localVersion.copyWith(
        title: conflict.serverVersion.title,  // take server's title
        priority: conflict.localVersion.priority,  // keep local priority
      ),
    );
  },
);
```

---

## Sync Engine Design

### Change Tracking

Every mutation (save, delete) generates a `SyncOperation`:

```dart
class SyncOperation {
  final String id;            // UUID
  final String modelType;     // 'Todo'
  final String recordId;      // record's primary key
  final OperationType type;   // create, update, delete
  final Map<String, dynamic> payload;  // full record or diff
  final Set<String> changedFields;     // for field-level merge
  final DateTime localTimestamp;
  final HybridLogicalClock hlc;        // for ordering
  final int retryCount;
  final SyncOpStatus status;  // pending, inFlight, synced, failed, conflicted
}
```

### Sync Flow

```
LOCAL WRITE:
  1. Write to SQLite immediately (user sees instant update)
  2. Create SyncOperation in the queue table
  3. If online → trigger push immediately
  4. If offline → queue persists, processed when connectivity returns

PUSH (Upload local changes):
  1. Dequeue oldest pending operations (batch up to N)
  2. Send to backend via adapter.push(operations)
  3. Backend responds with accepted/rejected/conflicted per operation
  4. Accepted → mark as synced, update server timestamp
  5. Rejected → retry with backoff
  6. Conflicted → invoke ConflictResolver

PULL (Download remote changes):
  1. Send lastSyncTimestamp to backend via adapter.pull(since)
  2. Backend returns all changes since that timestamp
  3. For each change:
     a. If no local modification → apply directly
     b. If local modification exists → invoke ConflictResolver
  4. Update lastSyncTimestamp

FULL SYNC CYCLE:
  Push first → then Pull → ensures server has our latest before we pull
```

### Hybrid Logical Clock (HLC)

Using HLC instead of wall-clock timestamps solves clock skew between devices:

```dart
class HybridLogicalClock {
  final int wallTime;      // milliseconds since epoch
  final int logicalCounter; // monotonically increasing for same wallTime
  final String nodeId;      // unique per device
  
  HLC increment();
  HLC merge(HLC remote);
  int compareTo(HLC other);
}
```

---

## Conflict Resolution Strategies (detailed)

### 1. Last Write Wins (LWW)
Compare HLC timestamps. Higher wins. Simple but can lose data.

### 2. Server Wins
Server version always takes precedence. Safe for admin-controlled data.

### 3. Client Wins  
Client version always takes precedence. Good for single-user data.

### 4. Field-Level Merge (like Realm)
Compare each field independently against the base version:
- If only client changed field → keep client's value
- If only server changed field → keep server's value  
- If both changed same field → fall back to LWW for that field (or surface to user)

### 5. Three-Way Merge
Using the base version (last synced state), compute diffs from both client and server, then merge non-overlapping changes. Overlapping changes trigger a sub-strategy.

### 6. Manual / User-Facing
Surface the conflict to the user via a callback or a conflict resolution UI. The ConflictLog stores unresolved conflicts that can be displayed.

### 7. CRDT (advanced)
For specific fields (like counters or text), use CRDT types that merge mathematically without conflicts.

---

## Backend Adapter Interface

```dart
abstract class BackendAdapter {
  /// Initialize connection (auth, etc.)
  Future<void> initialize(BackendConfig config);
  
  /// Push local changes to server. Returns results per operation.
  Future<List<PushResult>> push(List<SyncOperation> operations);
  
  /// Pull remote changes since timestamp.
  Future<PullResult> pull({
    required String modelType,
    required DateTime since,
    int? limit,
  });
  
  /// Subscribe to real-time changes (optional).
  Stream<RemoteChange>? subscribe(String modelType);
  
  /// Authenticate and return a token.
  Future<AuthToken> authenticate(AuthCredentials credentials);
  
  /// Dispose resources.
  Future<void> dispose();
}

class PushResult {
  final String operationId;
  final PushStatus status;  // accepted, rejected, conflicted
  final Map<String, dynamic>? serverVersion;  // if conflicted
  final String? errorMessage;
}

class PullResult {
  final List<RemoteChange> changes;
  final DateTime serverTimestamp;  // new "since" for next pull
  final bool hasMore;             // for pagination
}
```

---

## TEST PLAN

Tests are organized in layers, from unit to integration to end-to-end. 
**Tests should be written FIRST (TDD) before implementing each module.**

### Test Directory Structure

```
test/
├── unit/
│   ├── model/
│   │   ├── annotations_test.dart
│   │   ├── field_types_test.dart
│   │   └── relationships_test.dart
│   ├── sync/
│   │   ├── hybrid_logical_clock_test.dart
│   │   ├── change_tracker_test.dart
│   │   ├── operation_queue_test.dart
│   │   ├── sync_engine_test.dart
│   │   └── sync_scheduler_test.dart
│   ├── conflict/
│   │   ├── last_write_wins_test.dart
│   │   ├── server_wins_test.dart
│   │   ├── client_wins_test.dart
│   │   ├── field_level_merge_test.dart
│   │   ├── three_way_merge_test.dart
│   │   ├── manual_resolution_test.dart
│   │   └── conflict_log_test.dart
│   ├── storage/
│   │   ├── drift_storage_test.dart
│   │   ├── migration_engine_test.dart
│   │   └── encryption_test.dart
│   ├── repository/
│   │   ├── repository_crud_test.dart
│   │   ├── query_builder_test.dart
│   │   ├── watcher_test.dart
│   │   └── batch_operations_test.dart
│   ├── connectivity/
│   │   ├── connectivity_monitor_test.dart
│   │   └── sync_scheduler_test.dart
│   └── backend/
│       ├── backend_adapter_contract_test.dart
│       └── auth_provider_test.dart
│
├── integration/
│   ├── sync_flow_test.dart
│   ├── offline_to_online_test.dart
│   ├── multi_device_simulation_test.dart
│   ├── conflict_resolution_integration_test.dart
│   ├── large_dataset_sync_test.dart
│   ├── relationship_sync_test.dart
│   ├── migration_integration_test.dart
│   └── backend_adapters/                          # ✅ Phase 4
│       ├── rest_adapter_integration_test.dart      # REST + SyncEngine (5 tests)
│       ├── firebase_adapter_integration_test.dart  # Firebase + SyncEngine (5 tests)
│       └── supabase_adapter_integration_test.dart  # Supabase + SyncEngine (5 tests)
│
├── e2e/
│   ├── full_lifecycle_test.dart
│   ├── app_restart_sync_test.dart
│   ├── concurrent_writes_test.dart
│   └── stress_test.dart
│
├── codegen/
│   ├── model_generator_test.dart
│   ├── repository_generator_test.dart
│   ├── migration_generator_test.dart
│   └── schema_collector_test.dart
│
├── fixtures/
│   ├── models/                      # Test model classes
│   │   ├── todo.dart
│   │   ├── user.dart
│   │   ├── tag.dart
│   │   └── complex_model.dart       # All field types, relationships
│   ├── backends/
│   │   ├── mock_backend.dart        # In-memory backend for testing
│   │   ├── delayed_backend.dart     # Simulates latency
│   │   ├── failing_backend.dart     # Simulates errors
│   │   └── conflict_backend.dart    # Always returns conflicts
│   └── data/
│       ├── seed_data.dart           # Test data generators
│       └── conflict_scenarios.dart  # Pre-built conflict scenarios
│
└── helpers/
    ├── test_dart_data.dart       # Test initialization helper
    ├── sync_test_harness.dart       # Controls sync timing in tests
    └── clock_test_helper.dart       # Manipulate HLC in tests
```

---

### Detailed Test Cases

#### 1. Hybrid Logical Clock Tests (`hybrid_logical_clock_test.dart`)

```
group('HLC Creation'):
  ✓ creates with current wall time and counter 0
  ✓ creates with specific wall time and counter
  ✓ generates unique node ID per device

group('HLC Increment'):
  ✓ increments counter when wall time hasn't changed
  ✓ resets counter when wall time advances
  ✓ advances wall time if system clock is behind
  ✓ is monotonically increasing across rapid calls

group('HLC Merge'):
  ✓ takes max of wall times from local and remote
  ✓ increments counter when wall times are equal
  ✓ handles clock skew (remote far ahead)
  ✓ handles clock skew (remote far behind)
  ✓ preserves causality: if A→B then HLC(A) < HLC(B)

group('HLC Comparison'):
  ✓ earlier wall time < later wall time
  ✓ same wall time, lower counter < higher counter
  ✓ same wall time and counter, compares node ID deterministically
  ✓ equal HLCs return 0

group('HLC Serialization'):
  ✓ serializes to string correctly
  ✓ deserializes from string correctly
  ✓ roundtrip preserves all fields
  ✓ handles edge cases (epoch 0, max int counter)
```

#### 2. Change Tracker Tests (`change_tracker_test.dart`)

```
group('Tracking Creates'):
  ✓ records a create operation when a new record is saved
  ✓ captures full payload for create operations
  ✓ assigns HLC timestamp to operation
  ✓ tracks multiple creates in order

group('Tracking Updates'):
  ✓ records an update operation when existing record is modified
  ✓ captures only changed fields in the diff
  ✓ detects no-op updates (same values) and skips them
  ✓ coalesces multiple rapid updates to same record into one operation
  ✓ preserves field-level change history for merge

group('Tracking Deletes'):
  ✓ records a delete operation with the record ID
  ✓ soft-deletes by default (sets deletedAt)
  ✓ supports hard delete option
  ✓ coalesces create+delete into no-op (record never synced)
  ✓ coalesces update+delete into just delete

group('Tracking Batch Operations'):
  ✓ wraps batch operations in a single transaction marker
  ✓ all operations in batch share same transaction ID
  ✓ failed batch rolls back all tracked operations

group('Edge Cases'):
  ✓ handles concurrent modifications to different records
  ✓ handles rapid modifications to same record
  ✓ survives app restart (operations persisted)
  ✓ handles schema with all supported field types
  ✓ handles null fields correctly
  ✓ handles relationship fields (foreign keys)
```

#### 3. Operation Queue Tests (`operation_queue_test.dart`)

```
group('Enqueue'):
  ✓ adds operation to persistent queue
  ✓ operations persist across database close/reopen
  ✓ maintains FIFO order
  ✓ assigns incrementing sequence numbers
  ✓ deduplicates identical operations

group('Dequeue'):
  ✓ returns oldest pending operations first
  ✓ respects batch size limit
  ✓ marks dequeued operations as in-flight
  ✓ does not return in-flight operations
  ✓ returns empty list when queue is empty

group('Complete'):
  ✓ removes operation from queue on success
  ✓ marks operation as synced
  ✓ updates record's sync metadata

group('Retry'):
  ✓ returns failed operation to queue
  ✓ increments retry count
  ✓ applies exponential backoff to retry timing
  ✓ moves to dead-letter after max retries exceeded
  ✓ dead-letter operations are queryable for debugging

group('Priority'):
  ✓ delete operations processed before creates
  ✓ operations for same record maintain order
  ✓ manual priority override works

group('Persistence'):
  ✓ queue survives process kill
  ✓ queue survives database corruption gracefully
  ✓ in-flight operations reset to pending on app restart
  ✓ queue size is bounded (configurable max)
```

#### 4. Sync Engine Tests (`sync_engine_test.dart`)

```
group('Push Flow'):
  ✓ pushes pending operations to backend
  ✓ batches operations (configurable batch size)
  ✓ handles partial batch success (some accepted, some rejected)
  ✓ marks accepted operations as synced
  ✓ queues rejected operations for retry
  ✓ invokes conflict resolver for conflicted operations
  ✓ pauses push when offline
  ✓ resumes push when connectivity returns
  ✓ respects rate limiting from backend

group('Pull Flow'):
  ✓ pulls changes since last sync timestamp
  ✓ applies remote creates to local database
  ✓ applies remote updates to local database
  ✓ applies remote deletes (soft delete) to local database
  ✓ handles paginated pull (hasMore flag)
  ✓ updates lastSyncTimestamp after successful pull
  ✓ does not update lastSyncTimestamp on failed pull
  ✓ detects conflicts between local pending and remote changes
  ✓ skips pulling during active push

group('Full Sync Cycle'):
  ✓ push then pull in correct order
  ✓ handles empty push (nothing to send)
  ✓ handles empty pull (nothing new on server)
  ✓ handles simultaneous push and pull content
  ✓ sync is atomic per model type
  ✓ sync across multiple model types in dependency order
  ✓ sync is re-entrant safe (no double-sync)

group('Auto Sync'):
  ✓ triggers sync on connectivity change (offline → online)
  ✓ triggers sync on local write (debounced)
  ✓ triggers sync on real-time notification from backend
  ✓ triggers sync on periodic timer (configurable)
  ✓ does not sync when paused
  ✓ queues sync request during pause, executes on resume

group('Error Handling'):
  ✓ network timeout → retry with backoff
  ✓ 401 unauthorized → triggers re-auth flow
  ✓ 429 rate limit → respects Retry-After header
  ✓ 500 server error → retry with backoff
  ✓ malformed response → logs error, skips record
  ✓ partial failure in batch → processes successful items, retries failed

group('Sync Status'):
  ✓ emits 'syncing' when sync starts
  ✓ emits 'synced' when sync completes
  ✓ emits 'error' with details on failure
  ✓ emits 'offline' when no connectivity
  ✓ reports pendingOperations count
  ✓ reports lastSyncedAt timestamp
  ✓ reports conflicts list
```

#### 5. Conflict Resolution Tests

**`last_write_wins_test.dart`**
```
group('Last Write Wins'):
  ✓ picks record with higher HLC timestamp
  ✓ picks record with higher counter when wall times equal
  ✓ deterministic when HLCs are identical (uses node ID)
  ✓ works with create vs update conflict
  ✓ works with update vs delete conflict (delete wins if later)
  ✓ works with delete vs delete (no-op)
  ✓ logs the losing version in conflict log
```

**`field_level_merge_test.dart`**
```
group('Field Level Merge'):
  ✓ merges when client and server changed different fields
  ✓ client changed title, server changed priority → both kept
  ✓ both changed same field → falls back to LWW for that field
  ✓ one side deleted, other updated → configurable behavior
  ✓ handles null → value transitions
  ✓ handles value → null transitions
  ✓ handles relationship field changes
  ✓ ignores @SyncIgnore fields in merge
  ✓ respects per-field conflict strategy overrides

group('Three-Way Merge with Base'):
  ✓ uses base version to compute accurate diffs
  ✓ detects no real conflict when both made same change
  ✓ detects real conflict when changes are incompatible
  ✓ handles missing base version (falls back to two-way)
  ✓ handles all field types: String, int, double, bool, DateTime, enum
  ✓ handles List fields (set union, set intersection options)
  ✓ handles nested JSON fields (deep merge)
```

**`manual_resolution_test.dart`**
```
group('Manual Resolution'):
  ✓ invokes onConflict callback with full context
  ✓ callback receives localVersion, serverVersion, baseVersion
  ✓ callback receives list of conflicting field names
  ✓ accepts merge result from callback
  ✓ handles async callback
  ✓ handles callback timeout (falls back to LWW)
  ✓ queues unresolved conflicts for later resolution
  ✓ unresolved conflicts are queryable via DartData.conflicts
  ✓ resolving a queued conflict triggers sync
```

#### 6. Repository Tests (`repository_crud_test.dart`)

```
group('save()'):
  ✓ inserts new record when ID doesn't exist
  ✓ updates existing record when ID exists
  ✓ assigns UUID if no ID provided
  ✓ sets createdAt on insert
  ✓ updates updatedAt on update
  ✓ returns the saved record with all metadata
  ✓ triggers change tracker
  ✓ notifies watchers

group('findById()'):
  ✓ returns record when exists
  ✓ returns null when not found
  ✓ returns soft-deleted records when includeDeleted: true
  ✓ does not return soft-deleted records by default

group('findAll()'):
  ✓ returns all records when no filter
  ✓ filters by single condition
  ✓ filters by AND conditions
  ✓ filters by OR conditions
  ✓ orders by single field (asc/desc)
  ✓ orders by multiple fields
  ✓ limits results
  ✓ offsets results (pagination)
  ✓ combines where + orderBy + limit + offset

group('delete()'):
  ✓ soft-deletes by default (sets deletedAt)
  ✓ hard-deletes when specified
  ✓ triggers change tracker
  ✓ notifies watchers
  ✓ cascades delete to @HasMany when configured

group('batch()'):
  ✓ executes all operations atomically
  ✓ rolls back all on any failure
  ✓ creates single transaction in change tracker
  ✓ notifies watchers once after batch completes

group('watch()'):
  ✓ emits current value immediately
  ✓ emits on local update
  ✓ emits on remote sync update
  ✓ emits on delete
  ✓ closes cleanly on dispose
  ✓ multiple watchers on same record are independent

group('watchAll()'):
  ✓ emits matching records immediately
  ✓ re-emits when new matching record added
  ✓ re-emits when matching record updated
  ✓ re-emits when matching record deleted
  ✓ re-emits when record enters/exits filter criteria
  ✓ does not emit for changes to non-matching records
```

#### 7. Storage / Migration Tests (`migration_engine_test.dart`)

```
group('Auto Migration'):
  ✓ detects new table added
  ✓ detects table removed
  ✓ detects new column added to existing table
  ✓ detects column removed (marks deprecated, does not drop)
  ✓ detects column type change (creates new column, migrates data)
  ✓ detects new index added
  ✓ detects index removed
  ✓ handles migration from version 1 → 2
  ✓ handles migration from version 1 → 5 (sequential)
  ✓ preserves existing data during migration
  ✓ handles migration failure (rolls back)
  ✓ generates migration file that can be reviewed/edited

group('Encryption'):
  ✓ encrypts database with SQLCipher
  ✓ reads encrypted database with correct key
  ✓ fails gracefully with wrong key
  ✓ supports key rotation
  ✓ encrypted data is unreadable without key
```

#### 8. Integration Tests

**`offline_to_online_test.dart`**
```
group('Offline → Online Transition'):
  ✓ user creates 10 records offline
  ✓ user updates 5 records offline
  ✓ user deletes 2 records offline
  ✓ connectivity restored → all 17 operations sync successfully
  ✓ records appear on server in correct order
  ✓ local sync status updates to 'synced'
  ✓ no duplicate records on server

group('Online → Offline → Online'):
  ✓ user syncs initial data (online)
  ✓ connectivity lost
  ✓ user modifies data (offline) — UI updates instantly
  ✓ other device modifies same data (server has different version)
  ✓ connectivity restored
  ✓ conflict detected and resolved per strategy
  ✓ both devices converge to same state
```

**`multi_device_simulation_test.dart`**
```
group('Two Devices, Same User'):
  ✓ both devices pull same initial data
  ✓ device A creates record → device B receives it
  ✓ device A updates record → device B sees update
  ✓ device A deletes record → device B removes it
  ✓ both devices create different records → both synced
  ✓ both devices update DIFFERENT fields on same record → field merge works
  ✓ both devices update SAME field on same record → LWW resolves
  ✓ one device offline, other modifies data → sync on reconnect resolves

group('Rapid Fire'):
  ✓ 100 operations from each device simultaneously → all resolve
  ✓ no data loss
  ✓ no duplicate records
  ✓ eventual consistency achieved within 3 sync cycles
```

**`large_dataset_sync_test.dart`**
```
group('Performance'):
  ✓ initial sync of 10,000 records completes in < 10 seconds
  ✓ incremental sync of 100 changes completes in < 1 second
  ✓ local query of 10,000 records completes in < 100ms
  ✓ memory usage stays bounded during large sync
  ✓ database size is reasonable (< 2x raw data size)
  ✓ sync works with 50+ model types simultaneously
```

---

## Implementation Phases

### Phase 1: Foundation ✅ COMPLETE (288 tests)
- [x] Hybrid Logical Clock (41 tests)
- [x] Storage Engine (SQLite via sqlite3 package)
- [x] Model annotations + codegen (schema, toJson, fromJson)
- [x] Repository (CRUD, query builder, batch, watcher)
- [x] Barrel file + DartData initializer

### Phase 2: Sync Core ✅ COMPLETE (430 tests)
- [x] Change Tracker (no-op detection, coalescing, transactions)
- [x] Operation Queue (FIFO, retry, dead-letter, backoff)
- [x] Sync Engine (push/pull, debounced auto-sync, pause/resume)
- [x] Connectivity Monitor
- [x] Sync Scheduler
- [x] Backend Adapter interface + Auth Provider + Sync Protocol

### Phase 3: Conflict Resolution ✅ COMPLETE (503 tests)
- [x] LWW, Server Wins, Client Wins strategies
- [x] Field-Level Merge (per-field overrides, LWW fallback)
- [x] Three-Way Merge (list union, deep map merge, base version tracking)
- [x] Manual Resolution (async callback, timeout→LWW fallback)
- [x] Conflict Log (bounded audit trail)
- [x] SyncEngine integration (auto-resolve on push, re-queue resolved ops)
- [x] Deep equals utility (extracted from ChangeTracker)

### Phase 4: Backend Adapters ✅ COMPLETE (629 tests across all packages)
- [x] REST adapter (`dart_data_rest`) — `http` package, POST/PATCH/DELETE/GET, MockClient testing (47 tests)
- [x] Firebase adapter (`dart_data_firebase`) — Firestore REST API via `http`, no cloud_firestore (35 tests)
- [x] Supabase adapter (`dart_data_supabase`) — pure Dart `supabase` package, Realtime support (26 tests)
- [x] Integration tests per adapter with SyncEngine (15 tests in core)
- [x] 0 analysis issues across all adapter packages

### Phase 5: Developer Experience
- [ ] Reactive watching (streams)
- [ ] DartDataBuilder widget
- [ ] Migration engine (auto-diff)
- [ ] DevTools extension
- [ ] Encryption support

### Phase 6: Polish & Launch
- [ ] E2E tests
- [ ] Performance benchmarks
- [ ] Documentation site
- [ ] Example app (todo with multi-device sync)
- [ ] pub.dev publish

---
