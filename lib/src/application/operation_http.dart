import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/http/request.dart';
import 'package:harpy/src/http/response.dart';
import 'package:harpy/src/routing/router.dart';
import 'package:harpy/src/security/unique_json.dart';
import 'package:harpy/src/security/verified_principal.dart';
import 'package:shelf/shelf.dart' as shelf;

/// Resolves a verified identity from a trusted HTTP adapter.
typedef OperationIdentityResolver =
    FutureOr<VerifiedPrincipal?> Function(Request request);

/// A reviewed HTTP transport binding for an operation.
final class HttpOperationBinding<I, O> {
  /// Binds matching path fields, declared query fields and remaining JSON fields.
  HttpOperationBinding({
    required this.operation,
    required String method,
    required this.path,
    this.resolveIdentity,
    Iterable<String> queryFields = const [],
    this.successStatus = 200,
    this.maxBodyBytes = 64 * 1024,
  }) : method = method.toUpperCase(),
       queryFields = Set.unmodifiable(queryFields) {
    if (!_methods.contains(this.method) ||
        (this.method == 'GET' && !operation.readOnly) ||
        (path != '/' && !_pathPattern.hasMatch(path)) ||
        path.length > 512 ||
        successStatus < 200 ||
        successStatus > 299 ||
        const [204, 205].contains(successStatus) ||
        maxBodyBytes < 1 ||
        maxBodyBytes > 4 * 1024 * 1024 ||
        (operation.requiresPrincipal && resolveIdentity == null)) {
      _projectionError();
    }
    final pathKeys = _parameters.allMatches(path).map((match) => match[1]!);
    pathFields = Set.unmodifiable(pathKeys);
    if (pathFields.length != pathKeys.length ||
        pathFields.any(this.queryFields.contains)) {
      _projectionError();
    }
    final fields = operation.input.fields;
    for (final key in [...pathFields, ...this.queryFields]) {
      final field = fields[key];
      if (field == null ||
          field.nullable ||
          const [
            OperationFieldKind.object,
            OperationFieldKind.array,
          ].contains(field.kind) ||
          (pathFields.contains(key) && !field.required)) {
        _projectionError();
      }
    }
    bodySchema = OperationSchema({
      for (final field in fields.entries)
        if (!pathFields.contains(field.key) &&
            !this.queryFields.contains(field.key))
          field.key: field.value,
    });
    if (bodySchema.fields.isNotEmpty &&
        const ['GET', 'DELETE'].contains(this.method)) {
      _projectionError();
    }
  }

  static const _methods = {'GET', 'POST', 'PUT', 'PATCH', 'DELETE'};
  static final _pathPattern = RegExp(
    r'^(?:/(?:[a-zA-Z0-9_~-]+|:[a-zA-Z_][a-zA-Z0-9_]{0,63}))+$',
  );
  static final _parameters = RegExp(':([a-zA-Z_][a-zA-Z0-9_]*)');

  /// The transport-independent contract and implementation.
  final ApplicationOperation<I, O> operation;

  /// The registered HTTP method.
  final String method;

  /// Harpy route pattern, with named path segments.
  final String path;

  /// Resolves authenticated identity from supported credentials.
  final OperationIdentityResolver? resolveIdentity;

  /// The result status declared for a successful invocation.
  final int successStatus;

  /// The maximum raw request body size.
  final int maxBodyBytes;

  /// Input fields taken from query parameters. Repeated values are rejected.
  final Set<String> queryFields;

  /// Required input fields taken from path parameters.
  late final Set<String> pathFields;

  /// Accepted JSON body without fields coming from the path or query.
  late final OperationSchema bodySchema;

  /// Path as written in OpenAPI.
  String get templatePath =>
      path.replaceAllMapped(_parameters, (match) => '{${match[1]}}');

  String get _routeShape => path.replaceAll(_parameters, ':');

  /// HTTP adapter for regular Harpy or Shelf integration.
  Future<shelf.Response> handle(Request request, Response response) async {
    final correlationId = newOperationCorrelationId();
    try {
      if (request.method != method) {
        throw OperationProblem(
          'operation.method_not_allowed',
          405,
          'Method not allowed',
        );
      }
      final principal = await resolveIdentity?.call(request);
      if (operation.requiresPrincipal && principal == null) {
        throw OperationProblem(
          'operation.unauthenticated',
          401,
          'Authentication required',
        );
      }
      final values = await _readValues(request);
      final output = await operation.invoke(
        values,
        principal: principal,
        correlationId: correlationId,
      );
      return response
          .header('cache-control', 'no-store')
          .header('x-harpy-correlation-id', correlationId)
          .json(output, statusCode: successStatus);
    } on OperationProblem catch (problem) {
      return operationProblemResponse(problem, correlationId);
    } on Object {
      return operationProblemResponse(
        OperationProblem('operation.failed', 500, 'Operation failed'),
        correlationId,
      );
    }
  }

  Future<Map<String, Object?>> _readValues(Request request) async {
    final suppliedQuery = request.uri.queryParametersAll;
    final parsed = <String, Object?>{};
    final issues = <FieldIssue>[];
    if (suppliedQuery.keys.any((name) => !queryFields.contains(name))) {
      issues.add(FieldIssue('field.unknown', ''));
    }
    for (final key in [...pathFields, ...queryFields]) {
      if (issues.length >= 24) break;
      final routeValue = request.params[key];
      final values = routeValue == null ? suppliedQuery[key] : [routeValue];
      if (values == null) continue;
      if (values.length != 1) {
        issues.add(FieldIssue('field.duplicate', '/$key'));
        continue;
      }
      try {
        parsed[key] = operation.input.fields[key]!.parseText(values.single);
      } on FormatException {
        issues.add(FieldIssue('field.invalid_type', '/$key'));
      }
    }

    final String source;
    try {
      source = await readOperationBody(request, maxBodyBytes);
    } on FormatException {
      throw OperationProblem(
        'operation.malformed',
        400,
        'Invalid request encoding',
      );
    }
    if (source.isNotEmpty) {
      if (bodySchema.fields.isEmpty) {
        throw OperationProblem(
          'operation.unexpected_body',
          400,
          'Request body is not supported',
        );
      }
      final mediaType = request.contentType
          ?.split(';')
          .first
          .trim()
          .toLowerCase();
      if (mediaType != 'application/json') {
        throw OperationProblem(
          'operation.unsupported_media',
          415,
          'Expected application/json',
        );
      }
      final Map<String, Object?> json;
      try {
        json = decodeOperationJson(source);
      } on FormatException {
        throw OperationProblem(
          'operation.malformed',
          400,
          'Invalid or ambiguous JSON body',
        );
      }
      if (json.keys.any(
        (key) => pathFields.contains(key) || queryFields.contains(key),
      )) {
        issues.add(FieldIssue('field.wrong_source', ''));
      } else {
        parsed.addAll(json);
      }
    }
    if (issues.isNotEmpty) {
      throw OperationProblem(
        'operation.invalid_input',
        422,
        'Operation input is invalid',
        issues: issues,
      );
    }
    return parsed;
  }
}

Never _projectionError() => throw OperationProblem(
  'contract.unsupported_binding',
  400,
  'Unsupported or incomplete HTTP operation binding',
);

/// Collects documented bindings and reports ordinary routes without metadata.
final class HttpOperationRegistry {
  final _bindings = <HttpOperationBinding<Object?, Object?>>[];

  /// Registered contracts in registration order.
  List<HttpOperationBinding<Object?, Object?>> get bindings =>
      List.unmodifiable(_bindings);

  /// Installs a binding without altering existing route behavior.
  void register<I, O>(Router router, HttpOperationBinding<I, O> binding) {
    final method = binding.method;
    final shape = binding._routeShape;
    final probe = binding.path.replaceAll(
      HttpOperationBinding._parameters,
      'harpy_parameter',
    );
    if (_bindings.any(
          (entry) =>
              entry.operation.id == binding.operation.id ||
              (entry.method == method && entry._routeShape == shape),
        ) ||
        router.routes.any((route) => route.matches(method, probe))) {
      throw OperationProblem(
        'contract.route_conflict',
        409,
        'Operation route conflicts with an existing binding',
      );
    }
    router.match([method], binding.path, binding.handle);
    _bindings.add(binding);
  }

  /// Reports routes that remain callable but lack an HTTP operation contract.
  List<Map<String, Object?>> undocumentedRoutes(Router router) => [
    for (final route in router.routes)
      if (!_bindings.any(
        (binding) =>
            binding.method == route.method && binding.path == route.pattern,
      ))
        {
          'code': 'contract.undocumented_route',
          'method': route.method,
          'path': route.pattern,
        },
  ];
}

/// Serializes an operation failure as an RFC 9457 Problem Details response.
shelf.Response operationProblemResponse(
  OperationProblem problem,
  String correlationId,
) => shelf.Response(
  problem.status,
  body: jsonEncode(problem.toJson(correlationId)),
  headers: {
    HttpHeaders.contentTypeHeader: 'application/problem+json; charset=utf-8',
    HttpHeaders.cacheControlHeader: 'no-store',
    'x-harpy-correlation-id': correlationId,
    if (problem.status == 401) HttpHeaders.wwwAuthenticateHeader: 'Bearer',
  },
);

/// Reads a strict UTF-8 body against an actual byte limit.
Future<String> readOperationBody(Request request, int maxBytes) async {
  final declared = int.tryParse(
    request.headers[HttpHeaders.contentLengthHeader] ?? '',
  );
  if (declared != null && declared > maxBytes) throw _bodyTooLarge();
  final bytes = BytesBuilder(copy: false);
  final elapsed = Stopwatch()..start();
  const timeout = Duration(seconds: 15);
  final input = StreamIterator(request.read());
  try {
    while (true) {
      final remaining = timeout - elapsed.elapsed;
      if (remaining <= Duration.zero ||
          !await input.moveNext().timeout(remaining)) {
        break;
      }
      final chunk = input.current;
      if (chunk.length > maxBytes - bytes.length) throw _bodyTooLarge();
      bytes.add(chunk);
    }
    if (elapsed.elapsed >= timeout) {
      throw TimeoutException('Request body timed out');
    }
    return utf8.decode(bytes.takeBytes());
  } on TimeoutException {
    throw OperationProblem(
      'operation.request_timeout',
      408,
      'Request body timed out',
    );
  } finally {
    await input.cancel();
  }
}

OperationProblem _bodyTooLarge() => OperationProblem(
  'operation.body_too_large',
  413,
  'Request body exceeds its limit',
);

/// Decodes a single bounded-depth JSON object without accepting duplicate keys.
Map<String, Object?> decodeOperationJson(String source) {
  requireUniqueJsonKeys(source);
  final value = jsonDecode(source);
  if (value is! Map<String, Object?>) {
    throw const FormatException('Expected object');
  }
  return value;
}
