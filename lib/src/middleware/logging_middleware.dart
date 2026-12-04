import 'dart:convert';

import 'package:harpy/src/middleware/middleware.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:talker/talker.dart';

/// Request logging middleware
///
/// Logs HTTP requests with timing information and response status codes.
class LoggingMiddleware implements Middleware {
  /// Create logging middleware
  /// [logBody] determines whether to log request bodies (for POST, PUT, PATCH requests).
  /// [logHeaders] determines whether to log request headers.
  /// [logger] is an optional custom logging function (defaults to print).
  const LoggingMiddleware({
    this.logBody = false,
    this.logHeaders = false,
    this.logger,
  });

  /// Whether to log bounded previews of eligible request bodies
  final bool logBody;

  /// Whether to log request headers
  final bool logHeaders;

  /// Custom logger function (defaults to print)
  final Function(String)? logger;

  static const _credentialHeaders = {
    'authorization',
    'proxy-authorization',
    'cookie',
    'stripe-signature',
    'x-api-key',
    'x-csrf-token',
    'baggage',
    'referer',
    'tracestate',
  };

  static bool _isCredentialHeader(String name) =>
      _credentialHeaders.contains(name.toLowerCase());

  @override
  shelf.Middleware call() =>
      (shelf.Handler innerHandler) => (shelf.Request request) async {
        final startTime = DateTime.now();
        final method = request.method;
        final path = request.requestedUri.path;

        _log('→ $method $path');

        if (logHeaders) {
          final headers = {
            for (final header in request.headers.entries)
              header.key: _isCredentialHeader(header.key)
                  ? '[REDACTED]'
                  : header.value,
          };
          _log('  Headers: $headers');
        }

        var forwardedRequest = request;

        if (logBody &&
            _hasBody(request) &&
            !request.headers.keys.any(_isCredentialHeader) &&
            request.mimeType != 'application/x-www-form-urlencoded' &&
            request.mimeType != 'multipart/form-data') {
          forwardedRequest = request.change(body: _preview(request.read()));
        }

        try {
          final response = await innerHandler(forwardedRequest);
          final duration = DateTime.now().difference(startTime);
          final statusCode = response.statusCode;
          final statusEmoji = _getStatusEmoji(statusCode);

          _log(
            '← $statusEmoji $method $path - $statusCode (${duration.inMilliseconds}ms)',
          );

          return response;
        } on Object {
          final duration = DateTime.now().difference(startTime);
          _log('← ❌ $method $path - ERROR (${duration.inMilliseconds}ms)');

          rethrow;
        }
      };

  Stream<List<int>> _preview(Stream<List<int>> input) async* {
    const limit = 4096;
    final captured = <int>[];
    var truncated = false;
    await for (final chunk in input) {
      final room = limit - captured.length;
      if (chunk.length > room) truncated = true;
      captured.addAll(chunk.take(room));
      yield chunk;
    }
    final preview = utf8.decode(captured, allowMalformed: true);
    _log('  Body: ${jsonEncode(preview)}${truncated ? ' [truncated]' : ''}');
  }

  void _log(String message) {
    try {
      if (logger != null) {
        logger!(message);
      } else {
        Talker().debug(message);
      }
    } on Object {
      // Logger failure is observational and must not alter the response.
    }
  }

  bool _hasBody(shelf.Request request) {
    final method = request.method.toUpperCase();
    return method == 'POST' || method == 'PUT' || method == 'PATCH';
  }

  String _getStatusEmoji(int statusCode) {
    if (statusCode >= 200 && statusCode < 300) {
      return '✅'; // Success
    } else if (statusCode >= 300 && statusCode < 400) {
      return '↩️'; // Redirect
    } else if (statusCode >= 400 && statusCode < 500) {
      return '⚠️'; // Client error
    } else if (statusCode >= 500) {
      return '❌'; // Server error
    }
    return '📝';
  }
}

/// Convenience function to create logging middleware
shelf.Middleware logging({
  bool logBody = false,
  bool logHeaders = false,
  Function(String)? logger,
}) => LoggingMiddleware(
  logBody: logBody,
  logHeaders: logHeaders,
  logger: logger,
).call();
