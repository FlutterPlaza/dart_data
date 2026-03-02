import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/nullability_suffix.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:build/build.dart';
import 'package:dart_data/dart_data.dart';
import 'package:source_gen/source_gen.dart';

import 'type_mapper.dart';

/// Represents a collected field from a @SyncModel-annotated class.
class FieldInfo {
  /// The Dart field name (camelCase).
  final String dartName;

  /// The database column name (snake_case or custom).
  final String columnName;

  /// The Dart type as a string, e.g. `String`, `int`, `DateTime?`.
  final String dartType;

  /// The base Dart type without nullability suffix.
  final String baseType;

  /// Whether the field is the primary key (`@SyncId`).
  final bool isPrimaryKey;

  /// Whether the field should be indexed.
  final bool isIndexed;

  /// Whether the field is ignored (`@SyncIgnore`).
  final bool isIgnored;

  /// Whether the field is nullable.
  final bool isNullable;

  /// Whether the auto-generate flag is set on `@SyncId`.
  final bool autoGenerate;

  /// The default value expression from `@SyncField`, if any.
  final String? defaultValueExpression;

  /// Per-field conflict strategy override, if any.
  final String? conflictStrategy;

  /// Whether this field has a `@BelongsTo` relationship.
  final bool isBelongsTo;

  /// The foreign key table for `@BelongsTo` relationships.
  final String? foreignKeyTable;

  /// The foreign key column for `@BelongsTo` relationships.
  final String? foreignKeyColumn;

  const FieldInfo({
    required this.dartName,
    required this.columnName,
    required this.dartType,
    required this.baseType,
    this.isPrimaryKey = false,
    this.isIndexed = false,
    this.isIgnored = false,
    this.isNullable = false,
    this.autoGenerate = true,
    this.defaultValueExpression,
    this.conflictStrategy,
    this.isBelongsTo = false,
    this.foreignKeyTable,
    this.foreignKeyColumn,
  });
}

/// A `source_gen` generator that processes `@SyncModel` annotations
/// and produces schema classes with `toJson`/`fromJson` support.
///
/// For each annotated class, the generator outputs:
/// - A `<ClassName>Schema` class extending `ModelSchema<ClassName>`
/// - Column definitions derived from the class's fields
/// - Index definitions for fields marked with `@SyncField(index: true)`
/// - `fromJson` / `toJson` methods with proper type conversions
///
/// Fields annotated with `@SyncIgnore` are excluded from serialization.
/// The primary key field is identified by `@SyncId`.
class SyncModelGenerator extends GeneratorForAnnotation<SyncModel> {
  // Type checkers for the annotation types.
  static const _syncIdChecker = TypeChecker.fromRuntime(SyncId);
  static const _syncFieldChecker = TypeChecker.fromRuntime(SyncField);
  static const _syncIgnoreChecker = TypeChecker.fromRuntime(SyncIgnore);
  static const _belongsToChecker = TypeChecker.fromRuntime(BelongsTo);

  @override
  String generateForAnnotatedElement(
    Element element,
    ConstantReader annotation,
    BuildStep buildStep,
  ) {
    if (element is! ClassElement) {
      throw InvalidGenerationSourceError(
        '@SyncModel can only be applied to classes.',
        element: element,
      );
    }

    final classElement = element;
    final className = classElement.name;

    // Read annotation values
    final tableName =
        annotation.peek('tableName')?.stringValue ??
        TypeMapper.classNameToTableName(className);
    final conflictStrategy = readConflictStrategy(annotation);
    final syncPolicy = readSyncPolicy(annotation);

    // Collect fields
    final fields = collectFields(classElement);

    // Validate: must have exactly one @SyncId field
    final idFields = fields.where((f) => f.isPrimaryKey).toList();
    if (idFields.isEmpty) {
      throw InvalidGenerationSourceError(
        '@SyncModel class "$className" must have exactly one @SyncId field.',
        element: element,
      );
    }
    if (idFields.length > 1) {
      throw InvalidGenerationSourceError(
        '@SyncModel class "$className" has multiple @SyncId fields: '
        '${idFields.map((f) => f.dartName).join(', ')}. '
        'Only one primary key field is allowed.',
        element: element,
      );
    }

    // Generate the code
    final buffer = StringBuffer();

    // Generate Schema class
    buffer.writeln(
      generateSchema(
        className,
        tableName,
        fields,
        conflictStrategy,
        syncPolicy,
      ),
    );

    return buffer.toString();
  }

  /// Reads the `conflictStrategy` enum value from a `@SyncModel` annotation.
  ///
  /// Returns `null` if no conflict strategy was specified.
  static String? readConflictStrategy(ConstantReader annotation) {
    final reader = annotation.peek('conflictStrategy');
    if (reader == null || reader.isNull) return null;
    final enumValue = reader.objectValue;
    // Read the enum field name from the DartObject
    final enumIndex = enumValue.getField('index')?.toIntValue();
    if (enumIndex == null) return null;
    return ConflictStrategy.values[enumIndex].name;
  }

  /// Reads the `syncPolicy` enum value from a `@SyncModel` annotation.
  static String readSyncPolicy(ConstantReader annotation) {
    final reader = annotation.peek('syncPolicy');
    if (reader == null || reader.isNull) return 'auto';
    final enumValue = reader.objectValue;
    final enumIndex = enumValue.getField('index')?.toIntValue();
    if (enumIndex == null) return 'auto';
    return SyncPolicy.values[enumIndex].name;
  }

  /// Collects all fields from the class and its annotations.
  ///
  /// Inspects each field for `@SyncId`, `@SyncField`, `@SyncIgnore`,
  /// and `@BelongsTo` annotations.
  static List<FieldInfo> collectFields(ClassElement classElement) {
    final fields = <FieldInfo>[];

    for (final field in classElement.fields) {
      // Skip static and synthetic fields
      if (field.isStatic || field.isSynthetic) continue;

      final dartName = field.name;
      final dartType = field.type.getDisplayString(withNullability: true);
      final baseType = TypeMapper.stripNullability(dartType);
      final typeIsNullable =
          field.type.nullabilitySuffix == NullabilitySuffix.question;

      // Check for @SyncIgnore
      final isIgnored = _syncIgnoreChecker.hasAnnotationOfExact(field);

      // Check for @SyncId
      final syncIdAnnotation = _syncIdChecker.firstAnnotationOfExact(field);
      final isPrimaryKey = syncIdAnnotation != null;
      final autoGenerate =
          syncIdAnnotation?.getField('autoGenerate')?.toBoolValue() ?? true;

      // Check for @SyncField
      final syncFieldAnnotation = _syncFieldChecker.firstAnnotationOfExact(
        field,
      );
      final isIndexed =
          syncFieldAnnotation?.getField('index')?.toBoolValue() ?? false;
      final annotationNullable =
          syncFieldAnnotation?.getField('nullable')?.toBoolValue() ?? false;
      final customColumnName = syncFieldAnnotation
          ?.getField('columnName')
          ?.toStringValue();
      final fieldConflictStrategy = _readFieldConflictStrategy(
        syncFieldAnnotation,
      );

      // Determine column name
      final columnName = customColumnName ?? TypeMapper.toSnakeCase(dartName);

      // Check for @BelongsTo
      final belongsToAnnotation = _belongsToChecker.firstAnnotationOfExact(
        field,
      );
      final isBelongsTo = belongsToAnnotation != null;
      final foreignKey = belongsToAnnotation
          ?.getField('foreignKey')
          ?.toStringValue();

      fields.add(
        FieldInfo(
          dartName: dartName,
          columnName: columnName,
          dartType: dartType,
          baseType: baseType,
          isPrimaryKey: isPrimaryKey,
          isIndexed: isIndexed,
          isIgnored: isIgnored,
          isNullable: typeIsNullable || annotationNullable,
          autoGenerate: autoGenerate,
          defaultValueExpression: null, // Read from annotation if needed
          conflictStrategy: fieldConflictStrategy,
          isBelongsTo: isBelongsTo,
          foreignKeyTable: isBelongsTo
              ? _inferForeignKeyTable(field.type)
              : null,
          foreignKeyColumn: foreignKey,
        ),
      );
    }

    return fields;
  }

  /// Reads the per-field conflict strategy from a `@SyncField` DartObject.
  static String? _readFieldConflictStrategy(DartObject? syncFieldAnnotation) {
    if (syncFieldAnnotation == null) return null;
    final csObj = syncFieldAnnotation.getField('conflictStrategy');
    if (csObj == null || csObj.isNull) return null;
    final enumIndex = csObj.getField('index')?.toIntValue();
    if (enumIndex == null) return null;
    return ConflictStrategy.values[enumIndex].name;
  }

  /// Infers the foreign key table name from the type of a @BelongsTo field.
  static String? _inferForeignKeyTable(DartType type) {
    final typeName = type.getDisplayString(withNullability: true);
    final base = TypeMapper.stripNullability(typeName);
    return TypeMapper.classNameToTableName(base);
  }

  /// Generates the `<ClassName>Schema` class.
  static String generateSchema(
    String className,
    String tableName,
    List<FieldInfo> fields,
    String? conflictStrategy,
    String syncPolicy,
  ) {
    final buffer = StringBuffer();
    final nonIgnored = fields.where((f) => !f.isIgnored).toList();
    final idField = fields.firstWhere((f) => f.isPrimaryKey);
    final indexedFields = nonIgnored.where((f) => f.isIndexed).toList();

    buffer.writeln('// ignore_for_file: unnecessary_cast');
    buffer.writeln();
    buffer.writeln(
      'class ${className}Schema extends ModelSchema<$className> {',
    );

    // modelName
    buffer.writeln('  @override');
    buffer.writeln("  String get modelName => '$className';");
    buffer.writeln();

    // tableName
    buffer.writeln('  @override');
    buffer.writeln("  String get tableName => '$tableName';");
    buffer.writeln();

    // columns
    buffer.writeln('  @override');
    buffer.writeln('  List<ColumnDefinition> get columns => [');
    for (final field in nonIgnored) {
      buffer.writeln('    ${_generateColumnDefinition(field, tableName)},');
    }
    buffer.writeln('  ];');
    buffer.writeln();

    // indexes
    buffer.writeln('  @override');
    buffer.writeln('  List<IndexDefinition> get indexes => [');
    for (final field in indexedFields) {
      final indexName = 'idx_${tableName}_${field.columnName}';
      buffer.writeln(
        "    IndexDefinition(name: '$indexName', "
        "columns: ['${field.columnName}']),",
      );
    }
    buffer.writeln('  ];');
    buffer.writeln();

    // fromJson
    buffer.writeln('  @override');
    buffer.writeln(
      '  $className fromJson(Map<String, dynamic> json) => $className(',
    );
    for (final field in fields) {
      if (field.isIgnored) {
        // Use default value for ignored fields
        final defaultVal = TypeMapper.defaultValueForType(field.dartType);
        buffer.writeln('    ${field.dartName}: $defaultVal,');
      } else {
        final jsonAccess = "json['${field.columnName}']";
        final expr = TypeMapper.fromJsonExpression(
          jsonAccess,
          field.dartType,
          field.isNullable,
        );
        buffer.writeln('    ${field.dartName}: $expr,');
      }
    }
    buffer.writeln('  );');
    buffer.writeln();

    // toJson
    buffer.writeln('  @override');
    buffer.writeln('  Map<String, dynamic> toJson($className model) => {');
    for (final field in nonIgnored) {
      final fieldAccess = 'model.${field.dartName}';
      final expr = TypeMapper.toJsonExpression(
        fieldAccess,
        field.dartType,
        field.isNullable,
      );
      buffer.writeln("    '${field.columnName}': $expr,");
    }
    buffer.writeln('  };');
    buffer.writeln();

    // getId
    buffer.writeln('  @override');
    buffer.writeln(
      '  String getId($className model) => model.${idField.dartName};',
    );

    buffer.writeln('}');

    return buffer.toString();
  }

  /// Generates a single `ColumnDefinition(...)` expression string.
  static String _generateColumnDefinition(FieldInfo field, String tableName) {
    final parts = <String>[
      "name: '${field.columnName}'",
      "dartName: '${field.dartName}'",
      'sqliteType: ${TypeMapper.getSqliteTypeName(field.dartType)}',
    ];

    if (field.isPrimaryKey) {
      parts.add('isPrimaryKey: true');
    }
    if (field.isNullable) {
      parts.add('nullable: true');
    }
    if (field.isIndexed) {
      parts.add('isIndexed: true');
    }
    if (field.foreignKeyTable != null) {
      parts.add("foreignKeyTable: '${field.foreignKeyTable}'");
    }
    if (field.foreignKeyColumn != null) {
      parts.add("foreignKeyColumn: '${field.foreignKeyColumn}'");
    }

    return 'ColumnDefinition(${parts.join(', ')})';
  }
}
