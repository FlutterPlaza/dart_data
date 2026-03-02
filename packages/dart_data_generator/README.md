# dart_data_generator

[![pub package](https://img.shields.io/pub/v/dart_data_generator.svg)](https://pub.dev/packages/dart_data_generator)
[![CI](https://github.com/flutterplaza/dart_data/actions/workflows/ci.yml/badge.svg)](https://github.com/flutterplaza/dart_data/actions/workflows/ci.yml)
[![License: BSD-3](https://img.shields.io/badge/license-BSD--3-blue.svg)](https://opensource.org/licenses/BSD-3-Clause)

Code generator for [dart_data](https://pub.dev/packages/dart_data) — the SwiftData for Flutter.

Generates `ModelSchema` implementations, `toJson`/`fromJson` serialization, typed repositories, and migration diffs from `@SyncModel` annotations. No hand-written boilerplate.

## Installation

```yaml
dependencies:
  dart_data: ^0.1.0

dev_dependencies:
  dart_data_generator: ^0.1.0
  build_runner: ^2.4.0
```

## Usage

### 1. Annotate your model

```dart
import 'package:dart_data/dart_data.dart';

@SyncModel(tableName: 'todos')
class Todo {
  @SyncId()
  final String id;

  @SyncField(index: true)
  final String title;

  @SyncField()
  final bool completed;

  @SyncField(nullable: true, columnName: 'due_date')
  final DateTime? dueDate;

  Todo({required this.id, required this.title, this.completed = false, this.dueDate});
}
```

### 2. Run the generator

```bash
dart run build_runner build
```

This generates a `*.g.dart` file containing:

- `TodoSchema` — full `ModelSchema<Todo>` implementation with column definitions, indexes, and serialization
- Type-safe query helpers
- Migration diff support for schema versioning

### 3. Use the generated schema

```dart
final dd = await DartData.initialize(
  databasePath: 'app.db',
  schemas: [TodoSchema()],
);

final repo = dd.repository<Todo>(TodoSchema());
await repo.save(Todo(id: '', title: 'Ship it'));
```

## Annotations

| Annotation | Target | Description |
|---|---|---|
| `@SyncModel()` | Class | Marks a class for schema generation. Optional `tableName`. |
| `@SyncId()` | Field | Primary key. Auto-generates UUID if empty string is passed. |
| `@SyncField()` | Field | Persisted column. Options: `index`, `nullable`, `columnName`. |
| `@SyncIgnore()` | Field | Excluded from persistence. |
| `@SyncIndex()` | Class | Composite index definition. |

## Learn More

See the [dart_data documentation](https://pub.dev/packages/dart_data) for full framework docs.

## License

BSD 3-Clause. See [LICENSE](https://github.com/flutterplaza/dart_data/blob/main/LICENSE).
