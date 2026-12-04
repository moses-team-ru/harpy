import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:harpy/src/security/verified_principal.dart';

/// A diagnostic about a declared input field. Paths use JSON Pointer.
final class FieldIssue {
  /// Creates an issue with a stable rule code and a safe schema path.
  FieldIssue(this.code, this.path) {
    if (!_diagnosticCode.hasMatch(code) ||
        path.length > 256 ||
        (path.isNotEmpty && !path.startsWith('/')) ||
        path.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw ArgumentError('Invalid diagnostic code or field path');
    }
  }

  /// A stable, namespaced validation rule.
  final String code;

  /// JSON Pointer into the request body. An empty pointer identifies the root.
  final String path;

  /// A transport-independent issue.
  Map<String, Object?> toJson() => {'code': code, 'path': path};
}

final _diagnosticCode = RegExp(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*){1,5}$');
final _contractName = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$');
final _operationId = RegExp(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*){0,5}$');
final _correlationRandom = Random.secure();

/// Generates an opaque correlation reference without including request data.
String newOperationCorrelationId() => base64Url.encode(
  List<int>.generate(18, (_) => _correlationRandom.nextInt(256)),
);

/// A public application failure identified by a stable code.
final class OperationProblem implements Exception {
  /// Creates a public failure. [title] is static, public text.
  OperationProblem(
    this.code,
    this.status,
    this.title, {
    Iterable<FieldIssue> issues = const [],
  }) : issues = List.unmodifiable(issues.take(24)) {
    if (!_diagnosticCode.hasMatch(code) ||
        code.length > 96 ||
        status < 400 ||
        status > 599 ||
        title.isEmpty ||
        title.length > 160 ||
        title.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
      throw ArgumentError('Invalid public operation diagnostic');
    }
  }

  /// Machine-readable application code.
  final String code;

  /// HTTP status for this outcome.
  final int status;

  /// Short, public description.
  final String title;

  /// Bounded, safe field issues.
  final List<FieldIssue> issues;

  /// Serializes a versioned diagnostic or RFC 9457 response body.
  Map<String, Object?> toJson(String correlationId) => {
    'type': 'urn:harpy:problem:$code',
    'title': title,
    'status': status,
    'code': code,
    'correlationId': correlationId,
    if (issues.isNotEmpty)
      'errors': issues.map((issue) => issue.toJson()).toList(),
  };

  /// A structured CLI diagnostic.
  Map<String, Object?> toDiagnostic(String correlationId) => {
    'schemaVersion': 1,
    'error': toJson(correlationId),
  };

  @override
  String toString() => code;
}

/// The JSON shape of a declared field.
enum OperationFieldKind {
  /// Unicode text.
  text,

  /// A JSON integer within JavaScript's exact integer range.
  integer,

  /// A finite JSON number.
  number,

  /// A JSON boolean.
  boolean,

  /// A text value from a finite set.
  enumeration,

  /// An object with declared properties.
  object,

  /// An array of a declared item shape.
  array,

  /// An RFC 3339 full date.
  date,

  /// An RFC 3339 date and time with a time zone.
  dateTime,

  /// An opaque reference to an authorized attachment.
  attachment,
}

const _missing = _MissingValue();

class _MissingValue {
  const _MissingValue();
}

/// One field in an operation's JSON boundary.
final class OperationField {
  /// Declares constraints and optional create-time defaults.
  OperationField(
    this.kind, {
    this.required = false,
    this.nullable = false,
    this.sensitive = false,
    this.trim = false,
    this.minLength,
    this.maxLength,
    this.minimum,
    this.maximum,
    Iterable<String> values = const [],
    this.properties,
    this.items,
    Object? defaultValue = _missing,
  }) : values = List.unmodifiable(values) {
    final lengthBounded =
        kind == OperationFieldKind.text || kind == OperationFieldKind.array;
    final numberBounded =
        kind == OperationFieldKind.integer || kind == OperationFieldKind.number;
    if ((!lengthBounded && (minLength != null || maxLength != null)) ||
        (trim && kind != OperationFieldKind.text) ||
        (!numberBounded && (minimum != null || maximum != null)) ||
        (minLength ?? 0) < 0 ||
        (maxLength != null && maxLength! < (minLength ?? 0)) ||
        (minimum != null && !minimum!.isFinite) ||
        (maximum != null && !maximum!.isFinite) ||
        (minimum != null && maximum != null && minimum! > maximum!) ||
        (kind == OperationFieldKind.integer &&
            ((minimum ?? -_maxSafeInteger) > _maxSafeInteger ||
                (maximum ?? _maxSafeInteger) < -_maxSafeInteger)) ||
        (kind == OperationFieldKind.enumeration) != this.values.isNotEmpty ||
        this.values.toSet().length != this.values.length ||
        (kind == OperationFieldKind.object) != (properties != null) ||
        (kind == OperationFieldKind.array) != (items != null) ||
        (required && defaultValue != _missing) ||
        (sensitive && defaultValue != _missing)) {
      throw ArgumentError('Invalid operation field declaration');
    }
    if (defaultValue != _missing) {
      final issues = <FieldIssue>[];
      final normalized = _validate(
        defaultValue,
        '',
        issues,
        applyDefaults: true,
      );
      if (issues.isNotEmpty) {
        throw ArgumentError('Invalid operation field default');
      }
      _defaultValue = normalized;
    }
  }

  /// Declared JSON shape.
  final OperationFieldKind kind;

  /// Whether a supplied object must include this field.
  final bool required;

  /// Whether explicit null is accepted.
  final bool nullable;

  /// Whether a browser must omit this field from failed-submission redisplay.
  final bool sensitive;

  /// Whether string values are trimmed before testing length constraints.
  final bool trim;

  /// Minimum text length in Unicode code points or minimum array length.
  final int? minLength;

  /// Maximum text length in Unicode code points or maximum array length.
  final int? maxLength;

  /// Inclusive numeric lower bound.
  final num? minimum;

  /// Inclusive numeric upper bound.
  final num? maximum;

  /// Allowed enum values in declaration order.
  final List<String> values;

  /// Object properties, for object fields.
  final OperationSchema? properties;

  /// Array element declaration, for array fields.
  final OperationField? items;

  Object? _defaultValue = _missing;

  /// Whether omission on a creation input supplies a default.
  bool get hasDefault => _defaultValue != _missing;

  static const _maxSafeInteger = 9007199254740991;
  static const _attachmentPattern = r'^[A-Za-z0-9_-]{20,128}$';
  static final _date = RegExp(r'^([0-9]{4})-([0-9]{2})-([0-9]{2})$');
  static final _time = RegExp(
    '^([0-9]{4}-[0-9]{2}-[0-9]{2})[Tt]([01][0-9]|2[0-3]):'
    r'([0-5][0-9]):([0-5][0-9])(?:\.[0-9]+)?'
    r'(?:[Zz]|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])$',
  );
  static final _formInteger = RegExp(r'^-?(?:0|[1-9][0-9]*)$');
  static final _formNumber = RegExp(
    r'^-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?$',
  );

  /// Projects the supported constraints to JSON Schema 2020-12 vocabulary.
  Map<String, Object?> toJsonSchema() {
    final shape = switch (kind) {
      OperationFieldKind.text ||
      OperationFieldKind.enumeration ||
      OperationFieldKind.date ||
      OperationFieldKind.dateTime ||
      OperationFieldKind.attachment => 'string',
      OperationFieldKind.integer => 'integer',
      OperationFieldKind.number => 'number',
      OperationFieldKind.boolean => 'boolean',
      OperationFieldKind.object => 'object',
      OperationFieldKind.array => 'array',
    };
    final lower = kind == OperationFieldKind.integer
        ? max(-_maxSafeInteger, minimum ?? -_maxSafeInteger)
        : minimum;
    final upper = kind == OperationFieldKind.integer
        ? min(_maxSafeInteger, maximum ?? _maxSafeInteger)
        : maximum;
    return {
      ...?properties?.toJsonSchema(),
      'type': nullable ? [shape, 'null'] : shape,
      if (values.isNotEmpty) 'enum': [...values, if (nullable) null],
      if (trim) 'x-harpy-normalization': 'trim',
      if (!trim && minLength != null)
        (kind == OperationFieldKind.array ? 'minItems' : 'minLength'):
            minLength,
      if (!trim && maxLength != null)
        (kind == OperationFieldKind.array ? 'maxItems' : 'maxLength'):
            maxLength,
      if (trim && minLength != null) 'x-harpy-normalized-min-length': minLength,
      if (trim && maxLength != null) 'x-harpy-normalized-max-length': maxLength,
      if (lower != null) 'minimum': lower,
      if (upper != null) 'maximum': upper,
      if (kind == OperationFieldKind.date) 'format': 'date',
      if (kind == OperationFieldKind.dateTime) 'format': 'date-time',
      if (kind == OperationFieldKind.attachment) 'pattern': _attachmentPattern,
      if (items != null) 'items': items!.toJsonSchema(),
      if (hasDefault) 'default': _defaultValue,
    };
  }

  /// Parses one scalar value from a URL-encoded form, path or query string.
  Object parseText(String value) {
    final converted = switch (kind) {
      OperationFieldKind.integer =>
        _formInteger.hasMatch(value) ? int.tryParse(value) : null,
      OperationFieldKind.number =>
        _formNumber.hasMatch(value) ? num.tryParse(value) : null,
      OperationFieldKind.boolean => switch (value) {
        'true' => true,
        'false' => false,
        _ => null,
      },
      OperationFieldKind.object || OperationFieldKind.array => null,
      _ => value,
    };
    if (converted == null) throw const FormatException('Invalid scalar field');
    return converted;
  }

  Object? _validate(
    Object? value,
    String path,
    List<FieldIssue> issues, {
    required bool applyDefaults,
  }) {
    void issue(String rule) {
      if (issues.length < 24) issues.add(FieldIssue('field.$rule', path));
    }

    if (value == null) {
      if (!nullable) issue('null_not_allowed');
      return null;
    }

    switch (kind) {
      case OperationFieldKind.text:
      case OperationFieldKind.enumeration:
      case OperationFieldKind.date:
      case OperationFieldKind.dateTime:
      case OperationFieldKind.attachment:
        if (value is! String) {
          issue('invalid_type');
          return null;
        }
        final text = trim ? value.trim() : value;
        final length = text.runes.length;
        if (minLength != null && length < minLength!) issue('too_short');
        if (maxLength != null && length > maxLength!) issue('too_long');
        if (kind == OperationFieldKind.enumeration && !values.contains(text)) {
          issue('invalid_choice');
        }
        if (kind == OperationFieldKind.date && !_validDate(text)) {
          issue('invalid_date');
        }
        if (kind == OperationFieldKind.dateTime) {
          final match = _time.firstMatch(text);
          if (match == null ||
              match.end != text.length ||
              !_validDate(match[1]!)) {
            issue('invalid_date_time');
          }
        }
        if (kind == OperationFieldKind.attachment &&
            !RegExp(_attachmentPattern).hasMatch(text)) {
          issue('invalid_attachment');
        }
        return text;
      case OperationFieldKind.integer:
      case OperationFieldKind.number:
        if (value is! num || !value.isFinite) {
          issue('invalid_type');
          return null;
        }
        if (kind == OperationFieldKind.integer &&
            (value.abs() > _maxSafeInteger || value != value.truncate())) {
          issue('invalid_integer');
          return null;
        }
        if (minimum != null && value < minimum!) issue('below_minimum');
        if (maximum != null && value > maximum!) issue('above_maximum');
        return kind == OperationFieldKind.integer ? value.toInt() : value;
      case OperationFieldKind.boolean:
        if (value is! bool) issue('invalid_type');
        return value;
      case OperationFieldKind.object:
        if (value is! Map<String, Object?>) {
          issue('invalid_type');
          return null;
        }
        return properties!._validate(
          value,
          path,
          issues,
          applyDefaults: applyDefaults,
        );
      case OperationFieldKind.array:
        if (value is! List<Object?>) {
          issue('invalid_type');
          return null;
        }
        if (minLength != null && value.length < minLength!) issue('too_short');
        if (maxLength != null && value.length > maxLength!) issue('too_long');
        final normalized = <Object?>[];
        for (
          var index = 0;
          index < value.length && issues.length < 24;
          index++
        ) {
          normalized.add(
            items!._validate(
              value[index],
              _childPath(path, '$index'),
              issues,
              applyDefaults: applyDefaults,
            ),
          );
        }
        return List<Object?>.unmodifiable(normalized);
    }
  }

  static bool _validDate(String value) {
    final match = _date.firstMatch(value);
    if (match == null || match.end != value.length) return false;
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    final date = DateTime.utc(year, month, day);
    return date.year == year && date.month == month && date.day == day;
  }
}

String _childPath(String parent, String key) {
  final next = '$parent/$key';
  return next.length > 256 ? parent : next;
}

/// A closed JSON object schema shared by operation transports.
final class OperationSchema {
  /// Declares the fields accepted or emitted by the operation.
  OperationSchema(Map<String, OperationField> fields)
    : fields = Map.unmodifiable(fields) {
    if (this.fields.length > 128 ||
        this.fields.keys.any((key) => !_contractName.hasMatch(key))) {
      throw ArgumentError('Invalid operation schema field name or count');
    }
  }

  /// Fields in author-declared order.
  final Map<String, OperationField> fields;

  /// Projects the object schema, optionally as a self-contained document.
  Map<String, Object?> toJsonSchema({bool standalone = false}) {
    final keys = fields.keys.toList()..sort();
    final required = keys.where((key) => fields[key]!.required).toList();
    return {
      if (standalone)
        r'$schema': 'https://json-schema.org/draft/2020-12/schema',
      'type': 'object',
      'additionalProperties': false,
      'properties': {for (final key in keys) key: fields[key]!.toJsonSchema()},
      if (required.isNotEmpty) 'required': required,
    };
  }

  /// Validates a payload and preserves which fields and nulls were supplied.
  Map<String, Object?> validate(
    Map<String, Object?> values, {
    bool applyDefaults = false,
  }) {
    final issues = <FieldIssue>[];
    final normalized = _validate(
      values,
      '',
      issues,
      applyDefaults: applyDefaults,
    );
    if (issues.isNotEmpty) {
      throw OperationProblem(
        'operation.invalid_input',
        422,
        'Operation input is invalid',
        issues: issues,
      );
    }
    return normalized;
  }

  Map<String, Object?> _validate(
    Map<String, Object?> values,
    String path,
    List<FieldIssue> issues, {
    required bool applyDefaults,
  }) {
    // An unknown key may itself contain a secret. Report the containing object.
    if (issues.length < 24 &&
        values.keys.any((key) => !fields.containsKey(key))) {
      issues.add(FieldIssue('field.unknown', path));
    }
    final normalized = <String, Object?>{};
    for (final MapEntry(:key, value: field) in fields.entries) {
      if (issues.length >= 24) break;
      final child = _childPath(path, key);
      if (values.containsKey(key)) {
        normalized[key] = field._validate(
          values[key],
          child,
          issues,
          applyDefaults: applyDefaults,
        );
      } else if (field.required) {
        issues.add(FieldIssue('field.required', child));
      } else if (applyDefaults && field.hasDefault) {
        normalized[key] = field._defaultValue;
      }
    }
    return Map.unmodifiable(normalized);
  }
}

/// The trusted identity and correlation reference for one operation.
final class OperationContext {
  /// Creates a context for a transport invocation.
  const OperationContext(this.principal, this.correlationId);

  /// Verified caller, if the operation permits anonymous access.
  final VerifiedPrincipal? principal;

  /// Correlates the invocation with its public diagnostic.
  final String correlationId;
}

/// Reviewed effect classification used when exposing an operation.
enum OperationEffect {
  /// Business logic does not mutate data or trigger external effects.
  readOnly,

  /// The operation can mutate data or trigger an external effect.
  mutation,
}

/// Explicit transport-independent application operation and DTO mapping.
final class ApplicationOperation<I, O> {
  /// Creates a contract with a typed input decoder and output encoder.
  ApplicationOperation({
    required this.id,
    required this.version,
    required this.input,
    required this.output,
    required this.decode,
    required this.execute,
    required this.encode,
    this.authorize,
    this.requiresPrincipal = true,
    this.applyDefaults = false,
    this.effect = OperationEffect.mutation,
  }) {
    if (!_operationId.hasMatch(id) || id.length > 96 || version < 1) {
      throw ArgumentError('Invalid operation identifier or version');
    }
  }

  /// Stable operation identifier.
  final String id;

  /// Published application-contract version.
  final int version;

  /// Accepted input shape.
  final OperationSchema input;

  /// Published result shape.
  final OperationSchema output;

  /// Converts validated values to the operation's input DTO.
  final I Function(Map<String, Object?>) decode;

  /// Runs business rules and persistence with a trusted caller.
  final FutureOr<O> Function(OperationContext, I) execute;

  /// Converts the operation's result DTO to its public JSON representation.
  final Map<String, Object?> Function(O) encode;

  /// Optional operation-level policy. Check record access inside [execute].
  final FutureOr<bool> Function(OperationContext)? authorize;

  /// Whether invocation requires an authenticated caller.
  final bool requiresPrincipal;

  /// Whether to apply defaults to omitted input fields, typically on creation.
  final bool applyDefaults;

  /// Effect classification. The default restricts unclassified operations.
  final OperationEffect effect;

  /// Whether the reviewed classification permits read-only exposure.
  bool get readOnly => effect == OperationEffect.readOnly;

  /// Checks operation-level policy with no dependency on unvalidated input.
  Future<void> checkAccess(OperationContext context) async {
    if (requiresPrincipal && context.principal == null) {
      throw OperationProblem(
        'operation.unauthenticated',
        401,
        'Authentication required',
      );
    }
    final policy = authorize;
    if (policy != null && !await policy(context)) {
      throw OperationProblem('operation.denied', 403, 'Operation forbidden');
    }
  }

  /// Invokes the same application service from HTTP, a form or MCP.
  Future<Map<String, Object?>> invoke(
    Map<String, Object?> values, {
    required VerifiedPrincipal? principal,
    String? correlationId,
  }) async {
    try {
      final context = OperationContext(
        principal,
        correlationId ?? newOperationCorrelationId(),
      );
      await checkAccess(context);
      final inputDto = decode(
        input.validate(values, applyDefaults: applyDefaults),
      );
      final result = await execute(context, inputDto);
      try {
        return output.validate(encode(result));
      } on Object {
        throw OperationProblem('operation.failed', 500, 'Operation failed');
      }
    } on OperationProblem {
      rethrow;
    } on Object {
      throw OperationProblem('operation.failed', 500, 'Operation failed');
    }
  }
}
