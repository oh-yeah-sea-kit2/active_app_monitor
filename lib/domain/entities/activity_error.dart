enum ErrorType {
  fileAccess,
  dataCorruption,
  permissionDenied,
  networkError,
  diskFull,
  unknown,
}

class ActivityError implements Exception {
  final String message;
  final ErrorType type;
  final String? detail;
  final String? suggestion;

  const ActivityError({
    required this.message,
    required this.type,
    this.detail,
    this.suggestion,
  });

  @override
  String toString() => 'ActivityError(${type.name}): $message';
}
