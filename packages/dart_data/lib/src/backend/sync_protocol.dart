/// Defines the push/pull contract between the sync engine and a backend.
/// This is a higher-level abstraction over BackendAdapter that adds
/// retry semantics and batching logic.
class SyncProtocol {
  final int maxBatchSize;
  final int maxRetries;
  final Duration initialRetryDelay;
  final double retryBackoffMultiplier;
  final Duration maxRetryDelay;

  const SyncProtocol({
    this.maxBatchSize = 50,
    this.maxRetries = 5,
    this.initialRetryDelay = const Duration(seconds: 1),
    this.retryBackoffMultiplier = 2.0,
    this.maxRetryDelay = const Duration(minutes: 5),
  });

  /// Calculate the next retry delay using exponential backoff.
  Duration getRetryDelay(int retryCount) {
    var delay = initialRetryDelay;
    for (var i = 0; i < retryCount; i++) {
      delay = delay * retryBackoffMultiplier;
      if (delay > maxRetryDelay) {
        return maxRetryDelay;
      }
    }
    return delay;
  }
}
