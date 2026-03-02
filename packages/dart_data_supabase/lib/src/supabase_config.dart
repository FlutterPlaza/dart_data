import 'package:dart_data/dart_data.dart';

/// Configuration for the Supabase backend adapter.
class SupabaseConfig extends BackendConfig {
  /// The Supabase project URL (e.g., `https://abc.supabase.co`).
  final String supabaseUrl;

  /// The Supabase anon/service key.
  final String supabaseAnonKey;

  /// Maps model type names to Supabase table names.
  /// If not specified, the model type name lowercased + 's' is used.
  final Map<String, String> tableMapping;

  /// The column name used for incremental pull filtering.
  final String modifiedAtColumn;

  /// The primary key column name.
  final String primaryKeyColumn;

  const SupabaseConfig({
    required this.supabaseUrl,
    required this.supabaseAnonKey,
    this.tableMapping = const {},
    this.modifiedAtColumn = 'updated_at',
    this.primaryKeyColumn = 'id',
    super.headers = const {},
    super.timeout = const Duration(seconds: 30),
  }) : super(url: supabaseUrl);

  /// Get the Supabase table name for a model type.
  String tableFor(String modelType) {
    return tableMapping[modelType] ?? '${modelType.toLowerCase()}s';
  }
}
