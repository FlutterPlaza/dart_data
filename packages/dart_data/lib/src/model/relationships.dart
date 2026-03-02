import 'package:meta/meta.dart';

/// Specifies a belongs-to relationship (foreign key on this model)
@immutable
class BelongsTo {
  final String? foreignKey; // Column name, defaults to {fieldName}Id
  final bool eager; // Load eagerly with parent
  final String? inverseName; // Name of the inverse relationship

  const BelongsTo({this.foreignKey, this.eager = false, this.inverseName});
}

/// Specifies a has-many relationship (foreign key on other model)
@immutable
class HasMany {
  final String? foreignKey; // Column on child model
  final bool eager;
  final bool cascade; // Cascade deletes
  final String? inverseName;

  const HasMany({
    this.foreignKey,
    this.eager = false,
    this.cascade = false,
    this.inverseName,
  });
}

/// Specifies a has-one relationship (foreign key on other model, unique)
@immutable
class HasOne {
  final String? foreignKey;
  final bool eager;
  final bool cascade;
  final String? inverseName;

  const HasOne({
    this.foreignKey,
    this.eager = false,
    this.cascade = false,
    this.inverseName,
  });
}
