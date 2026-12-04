import 'dart:async';
import 'dart:convert';

import 'package:harpy/src/cli/workspace/workspace_tasks.dart';
import 'package:harpy/src/security/unique_json.dart';

/// Describes native availability without starting a process or checking login.
List<Map<String, Object?>> nativeProviderReadiness() => [
  for (final agent in workspaceAgents())
    {
      'profile': agent.executable,
      'name': agent.name,
      'adapter': 'native',
      'readiness': agent.installed
          ? 'installed_unverified'
          : 'executable_missing',
      'developmentAdapter': true,
      'authentication': 'unchecked',
      ..._unqualified,
    },
];

const _unqualified = {
  'verifiedExecution': false,
  'strictTokenBudget': false,
  'strictSpendBudget': false,
};

/// Builds and validates an ACP v1 initialize exchange for readiness only.
final class AcpReadiness {
  /// Sets the local client version for the initialization envelope.
  const AcpReadiness(this.clientVersion);

  /// Local Harpy version announced to the provider.
  final String clientVersion;

  /// Upper bound used by a transport before retaining an initialize response.
  static const maxResponseBytes = 32 * 1024;

  static const _id = 'harpy-readiness';
  static const _version = 1;

  /// Creates a single correlated request. No session capabilities are declared.
  Map<String, Object?> request() => {
    'jsonrpc': '2.0',
    'id': _id,
    'method': 'initialize',
    'params': {
      'protocolVersion': _version,
      'clientCapabilities': <String, Object?>{},
      'clientInfo': {'name': 'harpy', 'version': clientVersion},
    },
  };

  /// Reports readiness without a negotiated transport.
  Map<String, Object?> get unresolved => _base('initialization_required');

  /// Negotiates with an injected transport that supports only initialization.
  ///
  /// The transport owns connection teardown, framing and byte limits. This
  /// method never starts a session, sends workspace context or authenticates.
  Future<Map<String, Object?>> negotiate(
    FutureOr<String> Function(Map<String, Object?> request) initialize, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (timeout <= Duration.zero || timeout > const Duration(seconds: 10)) {
      throw ArgumentError('Invalid ACP readiness deadline.');
    }
    try {
      final raw = await Future.sync(
        () => initialize(request()),
      ).timeout(timeout);
      return inspectResponse(raw);
    } on TimeoutException {
      return _base('initialization_timed_out');
    } on Exception {
      return _base('transport_unavailable');
    }
  }

  /// Validates a recorded response without retaining raw provider metadata.
  Map<String, Object?> inspectResponse(String raw) {
    if (raw.length > maxResponseBytes ||
        utf8.encode(raw).length > maxResponseBytes) {
      return _base('initialization_response_too_large');
    }
    try {
      requireUniqueJsonKeys(raw);
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, Object?> ||
          decoded['jsonrpc'] != '2.0' ||
          decoded['id'] != _id) {
        return _base('invalid_initialization_response');
      }
      if (decoded.containsKey('error')) {
        return _base(
          decoded.containsKey('result')
              ? 'invalid_initialization_response'
              : 'initialization_rejected',
        );
      }
      final result = _object(decoded['result'], optional: false);
      final version = result['protocolVersion'];
      if (version is! int || version < 1) {
        return _base('invalid_initialization_response');
      }
      if (version != _version) {
        return {
          ..._base('unsupported_protocol_version'),
          'peerProtocolVersion': version,
        };
      }
      final caps = _object(result['agentCapabilities']);
      final prompt = _object(caps['promptCapabilities']);
      final mcp = _object(caps['mcpCapabilities']);
      final auth = result['authMethods'];
      if (auth != null &&
          (auth is! List<Object?> ||
              auth.any((entry) => entry is! Map<String, Object?>))) {
        return _base('invalid_initialization_response');
      }
      return {
        ..._base('initialization_compatible'),
        'negotiatedProtocolVersion': _version,
        'advertised': {
          'loadSession': _bool(caps, 'loadSession'),
          'imagePrompt': _bool(prompt, 'image'),
          'audioPrompt': _bool(prompt, 'audio'),
          'embeddedContext': _bool(prompt, 'embeddedContext'),
          'mcpHttp': _bool(mcp, 'http'),
          'mcpSse': _bool(mcp, 'sse'),
          'authenticationMethodCount': auth is List ? auth.length : 0,
        },
      };
    } on FormatException {
      return _base('invalid_initialization_response');
    }
  }

  Map<String, Object?> _base(String readiness) => {
    'profile': 'acp',
    'adapter': 'acp',
    'readiness': readiness,
    'supportedProtocolVersions': [_version],
    'authentication': 'unchecked',
    'developmentAdapter': false,
    ..._unqualified,
  };

  Map<String, Object?> _object(Object? value, {bool optional = true}) {
    if (value == null && optional) return {};
    if (value is Map<String, Object?>) return value;
    throw const FormatException('Expected ACP object');
  }

  bool _bool(Map<String, Object?> object, String key) {
    final value = object[key];
    if (value == null && !object.containsKey(key)) return false;
    if (value is bool) return value;
    throw const FormatException('Expected ACP Boolean capability');
  }
}
