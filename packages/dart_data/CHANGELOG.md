## 0.1.1

- Fix all static analysis issues for CI compliance
- Move Flutter example to `example_flutter/`, add pure Dart example for pub.dev
- Add README files for all packages
- Add pub.dev topics, issue tracker, and improved descriptions
- Add CONTRIBUTING.md, GitHub issue/PR templates

## 0.1.0

- **BREAKING**: Renamed from `flutter_data` to `dart_data` (pure Dart, no Flutter dependency)
  - `FlutterData` class → `DartData`
  - `package:flutter_data` → `package:dart_data`
  - `setupTestFlutterData()` → `setupTestDartData()`
  - `tearDownTestFlutterData()` → `tearDownTestDartData()`
- Initial release
