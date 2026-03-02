import 'package:build/build.dart';
import 'package:source_gen/source_gen.dart';

import 'src/model_generator.dart';

/// Entry point for build_runner.
///
/// Registers the [SyncModelGenerator] as a [SharedPartBuilder] so that
/// generated code is written into `.g.dart` part files alongside the
/// source model files.
///
/// Configuration in `build.yaml`:
/// ```yaml
/// builders:
///   sync_model:
///     import: "package:dart_data_generator/builder.dart"
///     builder_factories: ["syncModelBuilder"]
///     ...
/// ```
Builder syncModelBuilder(BuilderOptions options) =>
    SharedPartBuilder([SyncModelGenerator()], 'sync_model');
