import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/application/operation_http.dart';

/// Deterministic public projections of explicitly registered HTTP contracts.
final class OperationContractProjection {
  /// Captures the declarations to export.
  OperationContractProjection(
    Iterable<HttpOperationBinding<Object?, Object?>> bindings, {
    required this.title,
    required this.version,
  }) : _bindings = List.of(bindings)
         ..sort(
           (left, right) => left.operation.id.compareTo(right.operation.id),
         ) {
    final paths = <String, String>{};
    final distinctPaths = _bindings.every((binding) {
      final shape = binding.templatePath.replaceAll(
        RegExp(r'\{[^{}]+\}'),
        '{}',
      );
      return paths.putIfAbsent(shape, () => binding.templatePath) ==
          binding.templatePath;
    });
    if (!distinctPaths ||
        title.isEmpty ||
        version.isEmpty ||
        _bindings.map((binding) => binding.operation.id).toSet().length !=
            _bindings.length ||
        _bindings
                .map((binding) => (binding.method, binding.templatePath))
                .toSet()
                .length !=
            _bindings.length) {
      throw OperationProblem(
        'contract.invalid_projection',
        400,
        'Invalid public contract declarations',
      );
    }
  }

  /// OpenAPI application title.
  final String title;

  /// Version of the complete public HTTP contract.
  final String version;

  final List<HttpOperationBinding<Object?, Object?>> _bindings;

  /// Standalone self-contained JSON Schema 2020-12 definitions.
  Map<String, Object?> schemaBundle() => {
    r'$schema': 'https://json-schema.org/draft/2020-12/schema',
    r'$defs': {
      for (final binding in _bindings) ...{
        '${binding.operation.id}.input': binding.operation.input.toJsonSchema(),
        '${binding.operation.id}.result': binding.operation.output
            .toJsonSchema(),
      },
    },
  };

  /// OpenAPI 3.1.1 document scoped to declared JSON operations.
  Map<String, Object?> openApi() {
    final paths = <String, Map<String, Object?>>{};
    for (final binding in _bindings) {
      final operation = binding.operation;
      final path = paths.putIfAbsent(binding.templatePath, () => {});
      final params = [...binding.pathFields, ...binding.queryFields]..sort();
      path[binding.method.toLowerCase()] = {
        'operationId': operation.id,
        'x-harpy-contract-version': operation.version,
        'x-harpy-effect': operation.effect.name,
        if (binding.resolveIdentity != null)
          'security': [
            if (!operation.requiresPrincipal) <String, Object?>{},
            {'bearerAuth': <String>[]},
          ],
        if (params.isNotEmpty)
          'parameters': [
            for (final key in params)
              {
                'name': key,
                'in': binding.pathFields.contains(key) ? 'path' : 'query',
                'required': operation.input.fields[key]!.required,
                'schema': operation.input.fields[key]!.toJsonSchema(),
              },
          ],
        if (binding.bodySchema.fields.isNotEmpty)
          'requestBody': {
            'required': binding.bodySchema.fields.values.any(
              (field) => field.required,
            ),
            'content': {
              'application/json': {'schema': binding.bodySchema.toJsonSchema()},
            },
          },
        'responses': {
          '${binding.successStatus}': {
            'description': 'Operation result',
            'content': {
              'application/json': {
                'schema': {
                  r'$ref': '#/components/schemas/${operation.id}.result',
                },
              },
            },
          },
          'default': {
            'description': 'Operation problem',
            'content': {
              'application/problem+json': {
                'schema': {r'$ref': '#/components/schemas/HarpyProblem'},
              },
            },
          },
        },
      };
    }
    return {
      'openapi': '3.1.1',
      'info': {'title': title, 'version': version},
      'paths': paths,
      'components': {
        'schemas': {
          for (final binding in _bindings)
            '${binding.operation.id}.result': binding.operation.output
                .toJsonSchema(),
          'HarpyProblem': {
            'type': 'object',
            'required': ['type', 'title', 'status', 'code', 'correlationId'],
            'properties': {
              'type': {'type': 'string', 'format': 'uri'},
              'title': {'type': 'string'},
              'status': {'type': 'integer'},
              'code': {'type': 'string'},
              'correlationId': {'type': 'string'},
              'errors': {
                'type': 'array',
                'maxItems': 24,
                'items': {
                  'type': 'object',
                  'required': ['code', 'path'],
                  'properties': {
                    'code': {'type': 'string'},
                    'path': {'type': 'string'},
                  },
                },
              },
            },
          },
        },
        if (_bindings.any((binding) => binding.resolveIdentity != null))
          'securitySchemes': {
            'bearerAuth': {'type': 'http', 'scheme': 'bearer'},
          },
      },
    };
  }

  /// Digest of the deterministic OpenAPI document.
  String get digest =>
      sha256.convert(utf8.encode(jsonEncode(openApi()))).toString();

  /// Reports public changes that break acceptance of old input or output.
  List<Map<String, Object?>> breakingChanges(
    OperationContractProjection baseline,
  ) {
    final current = {
      for (final binding in _bindings) binding.operation.id: binding,
    };
    final changes = <Map<String, Object?>>[];
    for (final binding in baseline._bindings) {
      final id = binding.operation.id;
      final replacement = current[id];
      void add(String code, [String path = '']) =>
          changes.add({'code': code, 'operation': id, 'path': path});
      if (replacement == null) {
        add('contract.operation_removed');
        continue;
      }
      if (replacement.method != binding.method ||
          replacement.templatePath != binding.templatePath ||
          replacement.successStatus != binding.successStatus ||
          replacement.operation.effect != binding.operation.effect ||
          replacement.queryFields.length != binding.queryFields.length ||
          !replacement.queryFields.containsAll(binding.queryFields) ||
          (!binding.operation.requiresPrincipal &&
              replacement.operation.requiresPrincipal)) {
        add('contract.binding_changed');
      }
      _compareSchema(
        binding.operation.input,
        replacement.operation.input,
        '',
        add,
      );
      _compareSchema(
        replacement.operation.output,
        binding.operation.output,
        '',
        add,
      );
    }
    return List.unmodifiable(changes);
  }

  /// Generates a self-contained Dart client with an injectable JSON transport.
  String dartClient() {
    final out = StringBuffer(_dartClientPrelude);
    for (final binding in _bindings) {
      final name = _typeName(binding);
      _dartClass(out, '${name}_Input', binding.operation.input);
      _dartClass(out, '${name}_Result', binding.operation.output);
    }
    out.writeln('''
final class HarpyClient {
  const HarpyClient(this.baseUrl, this.transport, {this.bearerToken});

  final Uri baseUrl;
  final HarpyTransport transport;
  final String? bearerToken;
''');
    for (final binding in _bindings) {
      final name = _typeName(binding);
      out
        ..writeln(
          '  Future<${name}_Result> ${_methodName(binding)}(${name}_Input input) async {',
        )
        ..writeln('    final values = input.toJson();')
        ..writeln('    final path = ${_clientPath(binding, dart: true)};')
        ..writeln(
          '    final uri = baseUrl.resolve(path)${binding.queryFields.isEmpty ? '' : '.replace(queryParameters: {'}',
        );
      if (binding.queryFields.isNotEmpty) {
        for (final key in _sorted(binding.queryFields)) {
          out.writeln(
            "      if (values.containsKey('$key')) '$key': values['$key'].toString(),",
          );
        }
        out.writeln('    });');
      }
      out
        ..writeln('    final response = await transport(')
        ..writeln("      '${binding.method}', uri, {")
        ..writeln("        'accept': 'application/json',");
      if (binding.resolveIdentity != null) {
        out.writeln(
          r"        if (bearerToken != null) 'authorization': 'Bearer $bearerToken',",
        );
      }
      if (binding.bodySchema.fields.isNotEmpty) {
        out.writeln("        'content-type': 'application/json',");
      }
      out.writeln('      },');
      if (binding.bodySchema.fields.isEmpty) {
        out.writeln('      null,');
      } else {
        out.writeln('      jsonEncode({');
        for (final key in _sorted(binding.bodySchema.fields.keys)) {
          out.writeln(
            "        if (values.containsKey('$key')) '$key': values['$key'],",
          );
        }
        out.writeln('      }),');
      }
      out
        ..writeln('    );')
        ..writeln('    if (response.statusCode != ${binding.successStatus}) {')
        ..writeln(
          '      throw HarpyApiException(response.statusCode, _readProblem(response.body));',
        )
        ..writeln('    }')
        ..writeln('    final document = jsonDecode(response.body);')
        ..writeln(
          '    return ${name}_Result.fromJson(document as Map<String, Object?>);',
        )
        ..writeln('  }');
    }
    out.writeln('}');
    return out.toString();
  }

  /// Generates a self-contained TypeScript client using Fetch.
  String typeScriptClient() {
    final out = StringBuffer(_typeScriptClientPrelude);
    for (final binding in _bindings) {
      final name = _typeName(binding);
      out
        ..writeln(
          'export type ${name}_Input = ${_typeScriptObject(binding.operation.input)};',
        )
        ..writeln(
          'export type ${name}_Result = ${_typeScriptObject(binding.operation.output)};',
        );
    }
    out.writeln('''
export class HarpyClient {
  private readonly baseUrl: string;
  private readonly fetcher: typeof fetch;
  private readonly bearerToken?: string;

  constructor(baseUrl: string, fetcher: typeof fetch = fetch, bearerToken?: string) {
    this.baseUrl = baseUrl;
    this.fetcher = fetcher;
    if (bearerToken !== undefined) this.bearerToken = bearerToken;
  }
''');
    for (final binding in _bindings) {
      final name = _typeName(binding);
      out
        ..writeln(
          '  async ${_methodName(binding)}(input: ${name}_Input): Promise<${name}_Result> {',
        )
        ..writeln(
          '    const uri = new URL(${_clientPath(binding, dart: false)}, this.baseUrl);',
        );
      for (final key in _sorted(binding.queryFields)) {
        out.writeln(
          '    if (Object.prototype.hasOwnProperty.call(input, "$key") && input["$key"] !== undefined) uri.searchParams.set("$key", String(input["$key"]));',
        );
      }
      out
        ..writeln(
          '    const headers: Record<string, string> = { accept: "application/json" };',
        )
        ..write(
          binding.resolveIdentity == null
              ? ''
              : '    if (this.bearerToken !== undefined) headers.authorization = "Bearer " + this.bearerToken;\n',
        );
      final hasBody = binding.bodySchema.fields.isNotEmpty;
      if (hasBody) {
        out.writeln('    headers["content-type"] = "application/json";');
      }
      out
        ..writeln('    const response = await this.fetcher(uri, {')
        ..writeln('      method: "${binding.method}", headers,');
      if (hasBody) {
        out.writeln('      body: JSON.stringify({');
        for (final key in _sorted(binding.bodySchema.fields.keys)) {
          out.writeln(
            '        ["$key"]: Object.prototype.hasOwnProperty.call(input, "$key") ? input["$key"] : undefined,',
          );
        }
        out.writeln('      }),');
      }
      out
        ..writeln('    });')
        ..writeln('    if (response.status !== ${binding.successStatus}) {')
        ..writeln(
          '      const problem: unknown = await response.json().catch(() => null);',
        )
        ..writeln(
          '      throw new HarpyApiException(response.status, problem);',
        )
        ..writeln('    }')
        ..writeln('    const document: unknown = await response.json();')
        ..writeln('    return document as ${name}_Result;')
        ..writeln('  }');
    }
    out.writeln('}');
    return out.toString();
  }
}

const _dartClientPrelude = r'''
import 'dart:convert';

typedef HarpyTransport = Future<({int statusCode, String body})> Function(
  String method, Uri uri, Map<String, String> headers, String? body,
);

final class HarpyApiException implements Exception {
  const HarpyApiException(this.statusCode, this.problem);

  final int statusCode;
  final Object? problem;

  @override
  String toString() => 'Harpy API request failed ($statusCode)';
}

Object? _readProblem(String body) {
  try {
    return jsonDecode(body);
  } on FormatException {
    return null;
  }
}

/// Wraps a supplied optional value. Omit the wrapper to leave a field unchanged.
final class HarpyField<T> {
  const HarpyField(this.value);

  final T value;
}

String _pathPart(Object? value) {
  final text = value.toString();
  if (value == null || text.isEmpty || text == '.' || text == '..') {
    throw ArgumentError('Invalid Harpy path parameter');
  }
  return Uri.encodeComponent(text);
}

''';

const _typeScriptClientPrelude = '''
export class HarpyApiException extends Error {
  readonly statusCode: number;
  readonly problem: unknown;

  constructor(statusCode: number, problem: unknown) {
    super("Harpy API request failed (" + statusCode + ")");
    this.statusCode = statusCode;
    this.problem = problem;
  }
}

function pathPart(value: string | number | boolean): string {
  const text = String(value);
  if (text === "" || text === "." || text === "..") {
    throw new Error("Invalid Harpy path parameter");
  }
  return encodeURIComponent(text);
}

''';

String _typeName(HttpOperationBinding<Object?, Object?> binding) =>
    'Harpy_${binding.operation.id.replaceAll('.', r'$')}';
String _methodName(HttpOperationBinding<Object?, Object?> binding) =>
    'call_${binding.operation.id.replaceAll('.', r'$')}';

List<String> _sorted(Iterable<String> names) => names.toList()..sort();

String _clientPath(
  HttpOperationBinding<Object?, Object?> binding, {
  required bool dart,
}) {
  final out = StringBuffer();
  for (final segment in binding.path.split('/').skip(1)) {
    out.write('/');
    if (!segment.startsWith(':')) {
      out.write(segment);
      continue;
    }
    final key = segment.substring(1);
    if (dart) {
      out.write("${r'${'}_pathPart(values['$key'])}");
    } else {
      out.write('${r'${'}pathPart(input.$key)}');
    }
  }
  return dart ? "'$out'" : '`$out`';
}

String _nestedName(String parent, String key) => '${parent}_${key.length}_$key';

void _dartClass(StringBuffer out, String name, OperationSchema schema) {
  final keys = _sorted(schema.fields.keys);
  for (final key in keys) {
    _dartNested(out, _nestedName(name, key), schema.fields[key]!);
  }
  out.writeln('final class $name {');
  if (keys.isEmpty) {
    out.writeln('  const $name();');
  } else {
    out.writeln('  const $name({');
    for (final key in keys) {
      out.writeln(
        '    ${schema.fields[key]!.required ? 'required ' : ''}this.field_$key,',
      );
    }
    out.writeln('  });');
  }
  for (final key in keys) {
    final field = schema.fields[key]!;
    final type = _dartType(_nestedName(name, key), field);
    out.writeln(
      '  final ${field.required ? type : 'HarpyField<$type>?'} field_$key;',
    );
  }
  if (keys.isEmpty) {
    out.writeln(
      '  factory $name.fromJson(Map<String, Object?> values) => const $name();',
    );
  } else {
    out.writeln(
      '  factory $name.fromJson(Map<String, Object?> values) => $name(',
    );
    for (final key in keys) {
      final field = schema.fields[key]!;
      final expression = _dartDecode(
        _nestedName(name, key),
        field,
        "values['$key']",
      );
      final value = field.required
          ? expression
          : "values.containsKey('$key') ? HarpyField($expression) : null";
      out.writeln('    field_$key: $value,');
    }
    out.writeln('  );');
  }
  out.writeln('  Map<String, Object?> toJson() => {');
  for (final key in keys) {
    final field = schema.fields[key]!;
    final value = field.required ? 'field_$key' : 'field_$key!.value';
    final expression = _dartEncode(field, value);
    final presence = field.required ? '' : 'if (field_$key != null) ';
    out.writeln("    $presence'$key': $expression,");
  }
  out
    ..writeln('  };')
    ..writeln('}');
}

void _dartNested(StringBuffer out, String name, OperationField field) {
  if (field.properties case final properties?) {
    _dartClass(out, name, properties);
  }
  if (field.items case final items?) _dartNested(out, '${name}_item', items);
}

String _dartType(String name, OperationField field, {bool includeNull = true}) {
  final type = switch (field.kind) {
    OperationFieldKind.integer => 'int',
    OperationFieldKind.number => 'num',
    OperationFieldKind.boolean => 'bool',
    OperationFieldKind.object => name,
    OperationFieldKind.array =>
      'List<${_dartType('${name}_item', field.items!)}>',
    _ => 'String',
  };
  return field.nullable && includeNull ? '$type?' : type;
}

String _dartDecode(String name, OperationField field, String value) {
  final decoded = switch (field.kind) {
    OperationFieldKind.object =>
      '$name.fromJson($value as Map<String, Object?>)',
    OperationFieldKind.array =>
      '($value as List<Object?>).map((element) => ${_dartDecode('${name}_item', field.items!, 'element')}).toList()',
    _ => '$value as ${_dartType(name, field, includeNull: false)}',
  };
  return field.nullable ? '$value == null ? null : $decoded' : decoded;
}

String _dartEncode(OperationField field, String value) => switch (field.kind) {
  OperationFieldKind.object => '$value${field.nullable ? '?' : ''}.toJson()',
  OperationFieldKind.array =>
    '$value${field.nullable ? '?' : ''}.map((element) => ${_dartEncode(field.items!, 'element')}).toList()',
  _ => value,
};

String _typeScriptObject(OperationSchema schema) =>
    '{ ${_sorted(schema.fields.keys).map((key) {
      final field = schema.fields[key]!;
      return '"$key"${field.required ? '' : '?'}: ${_typeScriptType(field)};';
    }).join(' ')} }';

String _typeScriptType(OperationField field) {
  final type = switch (field.kind) {
    OperationFieldKind.integer || OperationFieldKind.number => 'number',
    OperationFieldKind.boolean => 'boolean',
    OperationFieldKind.object => _typeScriptObject(field.properties!),
    OperationFieldKind.array => 'Array<${_typeScriptType(field.items!)}>',
    OperationFieldKind.enumeration => field.values.map(jsonEncode).join(' | '),
    _ => 'string',
  };
  return field.nullable ? '$type | null' : type;
}

typedef _Change = void Function(String code, [String path]);

void _compareSchema(
  OperationSchema old,
  OperationSchema next,
  String prefix,
  _Change add,
) {
  for (final key in old.fields.keys) {
    final path = '$prefix/$key';
    final updated = next.fields[key];
    if (updated == null) {
      add('contract.field_removed', path);
    } else {
      _compareField(old.fields[key]!, updated, path, add);
    }
  }
  for (final key in next.fields.keys) {
    if (!old.fields.containsKey(key) && next.fields[key]!.required) {
      add('contract.field_now_required', '$prefix/$key');
    }
  }
}

void _compareField(
  OperationField old,
  OperationField next,
  String path,
  _Change add,
) {
  if (old.kind != next.kind ||
      (!old.required && next.required) ||
      (old.nullable && !next.nullable) ||
      old.trim != next.trim ||
      (next.minLength ?? 0) > (old.minLength ?? 0) ||
      (next.maxLength ?? double.infinity) <
          (old.maxLength ?? double.infinity) ||
      (next.minimum ?? double.negativeInfinity) >
          (old.minimum ?? double.negativeInfinity) ||
      (next.maximum ?? double.infinity) < (old.maximum ?? double.infinity) ||
      !next.values.toSet().containsAll(old.values)) {
    add('contract.field_narrowed', path);
  }
  if (old.properties != null && next.properties != null) {
    _compareSchema(old.properties!, next.properties!, path, add);
  }
  if (old.items != null && next.items != null) {
    _compareField(old.items!, next.items!, '$path/*', add);
  }
}
