# dart_data_supabase

[![pub package](https://img.shields.io/pub/v/dart_data_supabase.svg)](https://pub.dev/packages/dart_data_supabase)
[![CI](https://github.com/flutterplaza/dart_data/actions/workflows/ci.yml/badge.svg)](https://github.com/flutterplaza/dart_data/actions/workflows/ci.yml)
[![License: BSD-3](https://img.shields.io/badge/license-BSD--3-blue.svg)](https://opensource.org/licenses/BSD-3-Clause)

Supabase backend adapter for [dart_data](https://pub.dev/packages/dart_data) — the SwiftData for Flutter.

Sync your offline-first local database with Supabase. Uses PostgREST for CRUD, Realtime for live subscriptions, and GoTrue for authentication.

## Installation

```yaml
dependencies:
  dart_data: ^0.1.0
  dart_data_supabase: ^0.1.0
```

## Usage

```dart
import 'package:dart_data/dart_data.dart';
import 'package:dart_data_supabase/dart_data_supabase.dart';

final adapter = SupabaseAdapter(supabaseUrl: 'https://xyz.supabase.co');
await adapter.initialize(BackendConfig(
  headers: {'apikey': 'your-anon-key'},
));

final syncEngine = SyncEngine(
  adapter: adapter,
  queue: OperationQueue(storage: sqliteStorage),
  statusNotifier: SyncStatusNotifier(),
  modelTypes: ['Todo'],
);

await syncEngine.sync();
```

## Features

- **PostgREST** — CRUD operations via Supabase's auto-generated REST API.
- **Realtime** — Optional live subscriptions for instant remote change notifications.
- **GoTrue Auth** — Built-in authentication with Supabase's auth service.
- **Push & pull** — Full bidirectional sync with dart_data's operation queue.

## Learn More

See the [dart_data documentation](https://pub.dev/packages/dart_data) for full framework docs.

## License

BSD 3-Clause. See [LICENSE](https://github.com/flutterplaza/dart_data/blob/main/LICENSE).
