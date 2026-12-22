import 'package:dio/dio.dart';

/// The server's own reason for refusing ("Username already exists"), or null.
/// Never for a 5xx, whose text is not written for readers.
String? serverReason(DioException e) {
  if ((e.response?.statusCode ?? 500) >= 500) return null;
  final data = e.response?.data;
  final detail = data is Map ? data['detail'] : null;
  return detail is String && detail.isNotEmpty ? detail : null;
}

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
