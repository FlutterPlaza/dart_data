# dart_data Examples

## Flutter Todo App

A Material Design todo app demonstrating dart_data with persistent SQLite storage on mobile devices.

### Running

```bash
cd packages/dart_data/example
flutter run
```

### Features

- **Persistent storage** — file-based SQLite via `sqlite3_flutter_libs` + `path_provider`
- **Reactive UI** — `StreamBuilder` with `repo.watchAll()` for live updates
- **CRUD** — add (FAB + dialog), toggle completed (checkbox), delete (swipe or icon)
- **Data survives restarts** — kill and relaunch the app, todos persist

## CLI Example

A pure Dart CLI example demonstrating core dart_data features (in-memory SQLite).

### Running

From the `packages/dart_data` directory:

```bash
dart run example/cli_example.dart
```

### What it demonstrates

1. **Initialization** — `DartData.initialize()` with in-memory SQLite
2. **Model & Schema** — Defining a `Todo` model with a manual `TodoSchema`
3. **CRUD** — `save`, `findById`, `findAll`, `delete`
4. **Queries** — `QueryBuilder` filters and `OrderBy` sorting with pagination
5. **Watching** — Reactive `watchAll()` stream
6. **Batch operations** — Atomic multi-insert via `batch()`
7. **Soft & hard delete** — `delete()` vs `delete(hard: true)`
8. **Encryption** — `EncryptionConfig` with `SpyEncryptionPragmaRunner`
9. **Schema migration** — `MigrationConfig` with custom `MigrationStep`
