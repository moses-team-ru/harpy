import 'dart:async';
import 'dart:convert';

import 'package:harpy/src/providers/provider_readiness.dart';
import 'package:test/test.dart';

void main() {
  const probe = AcpReadiness('fixture-version');

  String response({
    Object id = 'harpy-readiness',
    Object version = 1,
    Map<String, Object?> fields = const {},
  }) => jsonEncode({
    'jsonrpc': '2.0',
    'id': id,
    'result': {'protocolVersion': version, ...fields},
  });

  test(
    'provider-acp-init-v1 declares no filesystem or terminal capability',
    () async {
      final messages = <Map<String, Object?>>[];
      final result = await probe.negotiate((request) {
        messages.add(request);
        return response(
          id: request['id']!,
          fields: {
            'agentCapabilities': {
              'loadSession': true,
              'promptCapabilities': {'embeddedContext': true},
              'mcpCapabilities': {'http': true},
            },
            'authMethods': [
              {'id': 'fixture', 'description': 'fixture-private-data'},
            ],
            'agentInfo': {'name': 'fixture-private-data'},
            '_meta': {'internal': 'fixture-private-data'},
          },
        );
      });
      expect(messages.single, {
        'jsonrpc': '2.0',
        'id': 'harpy-readiness',
        'method': 'initialize',
        'params': {
          'protocolVersion': 1,
          'clientCapabilities': <String, Object?>{},
          'clientInfo': {'name': 'harpy', 'version': 'fixture-version'},
        },
      });
      expect(result, containsPair('readiness', 'initialization_compatible'));
      expect(result, containsPair('negotiatedProtocolVersion', 1));
      expect(result, containsPair('verifiedExecution', false));
      expect(result, containsPair('developmentAdapter', false));
      expect(
        result,
        containsPair('advertised', {
          'loadSession': true,
          'imagePrompt': false,
          'audioPrompt': false,
          'embeddedContext': true,
          'mcpHttp': true,
          'mcpSse': false,
          'authenticationMethodCount': 1,
        }),
      );
      expect(jsonEncode(result), isNot(contains('fixture-private-data')));
    },
  );

  test(
    'provider-acp-reject-v1 refuses incompatible versions and malformed responses',
    () {
      expect(
        probe.inspectResponse(response(version: 2)),
        containsPair('readiness', 'unsupported_protocol_version'),
      );
      for (final malformed in [
        response(id: 'unrelated'),
        response(version: '1'),
        response(
          fields: {
            'agentCapabilities': {'loadSession': 'true'},
          },
        ),
        '{"jsonrpc":"2.0","id":"harpy-readiness","result":{"protocolVersion":2,"protocolVersion":1}}',
      ]) {
        expect(
          probe.inspectResponse(malformed),
          containsPair('readiness', 'invalid_initialization_response'),
        );
      }
      expect(
        probe.inspectResponse('x' * (AcpReadiness.maxResponseBytes + 1)),
        containsPair('readiness', 'initialization_response_too_large'),
      );
      final error = jsonEncode({
        'jsonrpc': '2.0',
        'id': 'harpy-readiness',
        'error': {'code': -32603, 'message': 'fixture-private-data'},
      });
      final rejected = probe.inspectResponse(error);
      expect(rejected, containsPair('readiness', 'initialization_rejected'));
      expect(jsonEncode(rejected), isNot(contains('fixture-private-data')));
    },
  );

  test(
    'provider-acp-timeout-v1 bounds negotiation without starting work',
    () async {
      final pending = Completer<String>();
      final result = await probe.negotiate(
        (_) => pending.future,
        timeout: const Duration(milliseconds: 10),
      );
      expect(result, containsPair('readiness', 'initialization_timed_out'));
      expect(result, containsPair('verifiedExecution', false));
      pending.complete(response());
    },
  );

  test(
    'native inventory reports only readiness facts and recognized adapters',
    () {
      final profiles = nativeProviderReadiness();
      expect(profiles.map((profile) => profile['profile']), [
        'codex',
        'claude',
        'mimo',
        'opencode',
      ]);
      expect(
        profiles,
        everyElement(
          allOf(
            containsPair('authentication', 'unchecked'),
            containsPair('strictSpendBudget', false),
            containsPair('verifiedExecution', false),
          ),
        ),
      );
    },
  );
}
