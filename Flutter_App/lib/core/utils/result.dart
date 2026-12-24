/// Lightweight failure representation across auth, cloud, local, and updates.
class AppFailure implements Exception {
  final String code;
  final String message;
  final int? statusCode;

  const AppFailure({
    required this.code,
    required this.message,
    this.statusCode,
  });

  @override
  String toString() => 'AppFailure($code, status=$statusCode): $message';
}

/// Minimal sealed Result type.
sealed class Result<T> {
  const Result();

  bool get isOk => this is Ok<T>;
  bool get isErr => this is Err<T>;

  T? get valueOrNull => this is Ok<T> ? (this as Ok<T>).value : null;
  AppFailure? get failureOrNull =>
      this is Err<T> ? (this as Err<T>).failure : null;
}

final class Ok<T> extends Result<T> {
  final T value;
  const Ok(this.value);
}

final class Err<T> extends Result<T> {
  final AppFailure failure;
  const Err(this.failure);
}
