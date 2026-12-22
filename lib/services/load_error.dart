import 'package:dio/dio.dart';

/// What to tell a reader when something didn't load: a cause they can act on,
/// never the exception text.
String loadErrorText(Object? error) {
  if (error is DioException && (error.response?.statusCode ?? 0) >= 500) {
    return "The server isn't responding. Try again in a moment.";
  }
  if (error is DioException && error.response == null) {
    return 'Check your connection and try again.';
  }
  return 'Something went wrong. Try again.';
}
