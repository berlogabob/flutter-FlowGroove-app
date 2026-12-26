/// Errors whose message is written for the person using the app; userMessage()
/// shows it as it is.
class UserException implements Exception {
  const UserException(this.message);

  final String message;

  @override
  String toString() => 'Exception: $message';
}

/// The same for places that already throw a [StateError].
class UserStateError extends StateError {
  UserStateError(super.message);
}
