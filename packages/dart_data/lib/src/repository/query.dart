/// Builds SQL WHERE clauses with parameterized queries to prevent injection.
///
/// Usage:
/// ```dart
/// final query = QueryBuilder()
///   .where('title', equals: 'Buy milk')
///   .and()
///   .where('completed', equals: 0);
/// ```
class QueryBuilder {
  final List<_QueryPart> _parts = [];
  final List<dynamic> _args = [];

  /// Add a WHERE condition.
  ///
  /// Exactly one named parameter should be provided per call.
  /// The value is added to the parameterized args list.
  QueryBuilder where(
    String column, {
    dynamic equals,
    dynamic notEquals,
    dynamic greaterThan,
    dynamic lessThan,
    dynamic greaterOrEqual,
    dynamic lessOrEqual,
    dynamic like,
    List<dynamic>? inList,
    bool? isNull,
  }) {
    if (equals != null) {
      _parts.add(_QueryPart('$column = ?'));
      _args.add(equals);
    } else if (notEquals != null) {
      _parts.add(_QueryPart('$column != ?'));
      _args.add(notEquals);
    } else if (greaterThan != null) {
      _parts.add(_QueryPart('$column > ?'));
      _args.add(greaterThan);
    } else if (lessThan != null) {
      _parts.add(_QueryPart('$column < ?'));
      _args.add(lessThan);
    } else if (greaterOrEqual != null) {
      _parts.add(_QueryPart('$column >= ?'));
      _args.add(greaterOrEqual);
    } else if (lessOrEqual != null) {
      _parts.add(_QueryPart('$column <= ?'));
      _args.add(lessOrEqual);
    } else if (like != null) {
      _parts.add(_QueryPart('$column LIKE ?'));
      _args.add(like);
    } else if (inList != null && inList.isNotEmpty) {
      final placeholders = List.filled(inList.length, '?').join(', ');
      _parts.add(_QueryPart('$column IN ($placeholders)'));
      _args.addAll(inList);
    } else if (isNull == true) {
      _parts.add(_QueryPart('$column IS NULL'));
    } else if (isNull == false) {
      _parts.add(_QueryPart('$column IS NOT NULL'));
    }
    return this;
  }

  /// Add an AND conjunction between conditions.
  QueryBuilder and() {
    _parts.add(_QueryPart(' AND '));
    return this;
  }

  /// Add an OR conjunction between conditions.
  QueryBuilder or() {
    _parts.add(_QueryPart(' OR '));
    return this;
  }

  /// Add a grouped sub-expression wrapped in parentheses.
  ///
  /// Usage:
  /// ```dart
  /// query.where('a', equals: 1).and().group((qb) {
  ///   qb.where('b', equals: 2).or().where('c', equals: 3);
  /// });
  /// ```
  QueryBuilder group(void Function(QueryBuilder qb) builder) {
    final inner = QueryBuilder();
    builder(inner);
    _parts.add(_QueryPart('(${inner.toSql()})'));
    _args.addAll(inner.args);
    return this;
  }

  /// Generate the SQL WHERE clause string.
  String toSql() => _parts.map((p) => p.sql).join();

  /// The parameterized arguments in order.
  List<dynamic> get args => List.unmodifiable(_args);
}

class _QueryPart {
  final String sql;
  _QueryPart(this.sql);
}

/// Builds SQL ORDER BY clauses.
///
/// Usage:
/// ```dart
/// final order = OrderBy('created_at', descending: true)
///   .thenBy('title');
/// ```
class OrderBy {
  final List<_OrderByClause> _clauses = [];

  OrderBy(String column, {bool descending = false}) {
    _clauses.add(_OrderByClause(column, descending));
  }

  /// Add an additional ordering column.
  OrderBy thenBy(String column, {bool descending = false}) {
    _clauses.add(_OrderByClause(column, descending));
    return this;
  }

  /// Generate the SQL ORDER BY clause string.
  String toSql() {
    return _clauses
        .map((c) => '${c.column} ${c.descending ? "DESC" : "ASC"}')
        .join(', ');
  }
}

class _OrderByClause {
  final String column;
  final bool descending;
  _OrderByClause(this.column, this.descending);
}
