# dart_data_rest

[![pub package](https://img.shields.io/pub/v/dart_data_rest.svg)](https://pub.dev/packages/dart_data_rest)
[![CI](https://github.com/flutterplaza/dart_data/actions/workflows/ci.yml/badge.svg)](https://github.com/flutterplaza/dart_data/actions/workflows/ci.yml)
[![License: BSD-3](https://img.shields.io/badge/license-BSD--3-blue.svg)](https://opensource.org/licenses/BSD-3-Clause)

REST backend adapter for [dart_data](https://pub.dev/packages/dart_data) — the SwiftData for Flutter.

Connect your offline-first local database to any REST API. Handles push, pull, pagination, and authentication out of the box.

## Installation

```yaml
dependencies:
  dart_data: ^0.1.0
  dart_data_rest: ^0.1.0
```

## Usage

```dart
import 'package:dart_data/dart_data.dart';
import 'package:dart_data_rest/dart_data_rest.dart';

final adapter = RestAdapter();
await adapter.initialize(BackendConfig(
  url: 'https://api.example.com',
  headers: {'Authorization': 'Bearer token'},
));

final syncEngine = SyncEngine(
  adapter: adapter,
  queue: OperationQueue(storage: sqliteStorage),
  statusNotifier: SyncStatusNotifier(),
  modelTypes: ['Todo'],
);

await syncEngine.sync();
```

## How It Works

The REST adapter maps dart_data sync operations to standard HTTP verbs:

| Operation | HTTP Method | Endpoint |
|---|---|---|
| Create | `POST` | `/todos` |
| Update | `PATCH` | `/todos/:id` |
| Delete | `DELETE` | `/todos/:id` |
| Pull | `GET` | `/todos?since=<timestamp>` |

Endpoint mapping and response parsing are configurable.

## Learn More

See the [dart_data documentation](https://pub.dev/packages/dart_data) for full framework docs.

## License

BSD 3-Clause. See [LICENSE](https://github.com/flutterplaza/dart_data/blob/main/LICENSE).
