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
  String? cursor;

  CursorPagination({this.cursorParam = 'cursor', this.limitParam = 'limit'});

  @override
  Map<String, String> queryParams(int page, int pageSize) => {
    if (cursor != null) cursorParam: cursor!,
    limitParam: '$pageSize',
  };
}
