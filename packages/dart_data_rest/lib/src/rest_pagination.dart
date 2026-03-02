/// Abstract pagination strategy for REST pull requests.
abstract class PaginationStrategy {
  /// Returns query parameters for the given page.
  Map<String, String> queryParams(int page, int pageSize);
}

/// Offset-based pagination: `?offset=20&limit=10`.
class OffsetLimitPagination implements PaginationStrategy {
  final String offsetParam;
  final String limitParam;

  const OffsetLimitPagination({
    this.offsetParam = 'offset',
    this.limitParam = 'limit',
  });

  @override
  Map<String, String> queryParams(int page, int pageSize) => {
    offsetParam: '${page * pageSize}',
    limitParam: '$pageSize',
  };
}

/// Cursor-based pagination: `?cursor=<value>&limit=10`.
class CursorPagination implements PaginationStrategy {
  final String cursorParam;
  final String limitParam;
  String? _cursor;

  CursorPagination({this.cursorParam = 'cursor', this.limitParam = 'limit'});

  /// Set the cursor value for the next request.
  set cursor(String? value) => _cursor = value;

  /// Get the current cursor value.
  String? get cursor => _cursor;

  @override
  Map<String, String> queryParams(int page, int pageSize) => {
    if (_cursor != null) cursorParam: _cursor!,
    limitParam: '$pageSize',
  };
}
