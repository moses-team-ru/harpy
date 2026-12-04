import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// MCP tool identifier for operations scoped to the active workspace turn.
const workspaceControlToolName = 'harpy_workspace';

/// Passes an authorized MCP call to the terminal that owns the project state.
class WorkspaceControl {
  WorkspaceControl._(this._server, this.token);

  final HttpServer _server;
  bool _active = true;

  /// Private capability for the lifetime of the turn.
  final String token;

  /// Loopback port of the current turn.
  int get port => _server.port;

  /// Starts a server bound to loopback with a fresh capability.
  static Future<WorkspaceControl> start(
    Map<String, Object?> Function(Map<String, dynamic> arguments) call,
  ) async {
    final random = Random.secure();
    final token = base64Url.encode(
      List.generate(32, (_) => random.nextInt(256)),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final control = WorkspaceControl._(server, token);
    server.listen((request) => control._handle(request, call).ignore());
    return control;
  }

  Future<void> _handle(
    HttpRequest request,
    Map<String, Object?> Function(Map<String, dynamic> arguments) call,
  ) async {
    final response = request.response;
    response.headers.contentType = ContentType.json;
    try {
      if (request.method != 'POST' ||
          request.uri.path != '/' ||
          request.headers.value(HttpHeaders.authorizationHeader) !=
              'Bearer $token') {
        response.statusCode = HttpStatus.forbidden;
        return;
      }
      final bytes = <int>[];
      await for (final chunk in request.timeout(const Duration(seconds: 5))) {
        if (bytes.length + chunk.length > 64 * 1024) {
          throw const FormatException('Workspace request is too large.');
        }
        bytes.addAll(chunk);
      }
      final arguments = jsonDecode(utf8.decode(bytes));
      if (arguments is! Map<String, dynamic>) {
        throw const FormatException('Expected workspace tool arguments.');
      }
      if (!_active) {
        throw const FormatException('The active agent turn has ended.');
      }
      response.write(jsonEncode(call(arguments)));
    } on FormatException catch (error) {
      response.write(jsonEncode({'error': error.message}));
    } on Exception {
      response.write(jsonEncode({'error': 'Workspace operation failed.'}));
    } finally {
      await response.close();
    }
  }

  /// Revokes access when the provider turn finishes.
  void close() {
    _active = false;
    _server.close(force: true).ignore();
  }
}

/// Calls the active workspace from its managed development MCP process.
Future<Map<String, dynamic>> callWorkspaceControl(
  int port,
  String token,
  Map<String, dynamic> arguments,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 3)
    ..findProxy = (_) => 'DIRECT';
  try {
    final request = await client.post('127.0.0.1', port, '/');
    request.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.authorizationHeader, 'Bearer $token');
    request.write(jsonEncode(arguments));
    final response = await request.close().timeout(const Duration(seconds: 10));
    if (response.statusCode != HttpStatus.ok) {
      return {'error': 'Workspace access was denied.'};
    }
    return jsonDecode(await utf8.decoder.bind(response).join())
        as Map<String, dynamic>;
  } on Exception {
    return {'error': 'Workspace session is unavailable.'};
  } finally {
    client.close(force: true);
  }
}
