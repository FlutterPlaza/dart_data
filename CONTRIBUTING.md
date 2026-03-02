# Contributing to dart_data

Thanks for your interest in contributing! Here's how to get started.

## Development Setup

1. **Clone the repository**

   ```bash
   git clone https://github.com/flutterplaza/dart_data.git
   cd dart_data
   ```

2. **Install dependencies**

   ```bash
   dart pub get
   ```

3. **Run tests**

   ```bash
   # All packages
   cd packages/dart_data && dart test && cd ../..
   cd packages/dart_data_generator && dart test && cd ../..
   cd packages/dart_data_rest && dart test && cd ../..
   cd packages/dart_data_firebase && dart test && cd ../..
   cd packages/dart_data_supabase && dart test && cd ../..
   ```

   Or with [Melos](https://melos.invertase.dev/):

   ```bash
   melos run test
   ```

4. **Run analysis**

   ```bash
   melos run analyze
   ```

## Project Structure

This is a monorepo with 5 packages:

```
packages/
  dart_data/            Core framework
  dart_data_generator/  Code generation via build_runner
  dart_data_rest/       REST backend adapter
  dart_data_firebase/   Firebase Firestore adapter
  dart_data_supabase/   Supabase adapter
```

## Submitting Changes

1. Fork the repository
2. Create a feature branch from `main`
3. Make your changes
4. Ensure all tests pass and analysis is clean
5. Submit a pull request

### Commit Messages

Use clear, descriptive commit messages. Prefix with the package name when the change is scoped:

```
dart_data: add support for composite primary keys
dart_data_rest: fix pagination header parsing
```

### Code Style

- Follow the existing code style and Dart conventions
- Run `dart format .` before committing
- All public APIs should have dartdoc comments

## Reporting Issues

File issues at [github.com/flutterplaza/dart_data/issues](https://github.com/flutterplaza/dart_data/issues). Include:

- Dart SDK version (`dart --version`)
- Package version
- Minimal reproduction code
- Expected vs actual behavior

## License

By contributing, you agree that your contributions will be licensed under the BSD 3-Clause License.
