import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/application/browser_identity.dart';
import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/application/operation_http.dart';
import 'package:harpy/src/http/request.dart';
import 'package:harpy/src/http/response.dart';
import 'package:harpy/src/routing/router.dart';
import 'package:shelf/shelf.dart' as shelf;

/// A supported server-rendered control type.
enum FormControl {
  /// Standard field-derived input.
  automatic,

  /// Multiline text.
  textarea,

  /// A password input which is never prefilled.
  password,

  /// A text input with email keyboard hints.
  email,
}

/// A field's presentation metadata, separate from its validation contract.
final class BrowserFormField {
  /// Declares a field bound to one operation key.
  const BrowserFormField(
    this.name,
    this.label, {
    this.help,
    this.control = FormControl.automatic,
  });

  /// Operation field key.
  final String name;

  /// Visible, programmatic label.
  final String label;

  /// Optional field instructions.
  final String? help;

  /// Rendering hint.
  final FormControl control;
}

/// A group of related fields rendered as a fieldset.
final class BrowserFormSection {
  /// A named group in display order.
  BrowserFormSection(this.title, Iterable<BrowserFormField> fields)
    : fields = List.unmodifiable(fields);

  /// Accessible section legend.
  final String title;

  /// Field configuration in display order.
  final List<BrowserFormField> fields;
}

/// Built-in form color tokens.
enum BrowserFormTheme {
  /// Light background and dark text.
  light,

  /// Dark background and light text.
  dark,
}

/// A declarative layout for the operation's editable browser inputs.
final class BrowserFormLayout {
  /// Creates a responsive layout. Version one supports single/two-column grids.
  BrowserFormLayout({
    required this.title,
    required Iterable<BrowserFormSection> sections,
    this.version = 1,
    this.columns = 1,
    this.theme = BrowserFormTheme.light,
  }) : sections = List.unmodifiable(sections) {
    if (version != 1 ||
        columns < 1 ||
        columns > 2 ||
        title.trim().isEmpty ||
        this.sections.isEmpty ||
        this.sections.any(
          (section) => section.title.trim().isEmpty || section.fields.isEmpty,
        )) {
      throw ArgumentError('Invalid browser form layout');
    }
  }

  /// Displayed form title.
  final String title;

  /// Published layout configuration version.
  final int version;

  /// Maximum columns at comfortable screen widths.
  final int columns;

  /// Color token preset.
  final BrowserFormTheme theme;

  /// Layout sections in display order.
  final List<BrowserFormSection> sections;
}

/// Loads current values using the trusted principal and scoped route fields.
typedef BrowserFormLoader =
    FutureOr<Map<String, Object?>> Function(
      OperationContext context,
      Map<String, Object?> routeValues,
    );

/// A cookie-authenticated browser binding for a shared edit operation.
final class BrowserOperationForm<I, O> {
  /// Routes browser edits through the same operation used by JSON clients.
  BrowserOperationForm({
    required this.operation,
    required this.sessions,
    required this.layout,
    required this.path,
    required this.load,
    this.successPath,
    this.versionField,
    this.maxBodyBytes = 64 * 1024,
  }) {
    if (!_routePattern.hasMatch(path) ||
        (successPath != null && !isLocalBrowserPath(successPath!)) ||
        !operation.requiresPrincipal ||
        maxBodyBytes < 1 ||
        maxBodyBytes > 1024 * 1024) {
      throw ArgumentError('Invalid browser operation binding');
    }
    final fields = operation.input.fields;
    final parameters = _parameterPattern
        .allMatches(path)
        .map((match) => match[1]!);
    _routeFields = Set.unmodifiable(parameters);
    if (_routeFields.length != parameters.length ||
        _routeFields.any(
          (key) => !_supportsScalar(fields[key], required: true),
        )) {
      throw ArgumentError('Invalid browser route fields');
    }
    if (versionField != null &&
        (!_supportsScalar(fields[versionField], required: true) ||
            fields[versionField]?.kind != OperationFieldKind.integer ||
            _routeFields.contains(versionField))) {
      throw ArgumentError('Invalid expected version field');
    }
    final config = <String, BrowserFormField>{};
    for (final entry in layout.sections.expand((section) => section.fields)) {
      final key = entry.name;
      final field = fields[key];
      if (!_supportsScalar(field) ||
          _routeFields.contains(key) ||
          key == versionField ||
          key.startsWith('__') ||
          entry.label.trim().isEmpty ||
          config.containsKey(key) ||
          (entry.control != FormControl.automatic &&
              field!.kind != OperationFieldKind.text)) {
        throw ArgumentError('Invalid browser field configuration');
      }
      config[key] = entry;
    }
    _editable = Map.unmodifiable(config);
  }

  static final _routePattern = RegExp(
    r'^(?:/(?:[a-zA-Z0-9_~-]+|:[A-Za-z_][A-Za-z0-9_]{0,63}))+$',
  );
  static final _parameterPattern = RegExp(':([A-Za-z_][A-Za-z0-9_]*)');
  static final _invalidPercent = RegExp('%(?![0-9A-Fa-f]{2})');
  static const _html = HtmlEscape();
  static const _csrf = '__csrf';
  static const _version = '__version';
  static const _mode = '__mode_';

  /// The shared application operation.
  final ApplicationOperation<I, O> operation;

  /// Manages cookie authentication and CSRF.
  final BrowserSessions sessions;

  /// Declared field groups and display controls.
  final BrowserFormLayout layout;

  /// Harpy route pattern for GET and POST.
  final String path;

  /// Required record loader. Apply trusted tenant scoping before finding rows.
  final BrowserFormLoader load;

  /// Fixed local redirect after successful edits. Defaults to this form's path.
  final String? successPath;

  /// Required field carrying the server-loaded expected record version.
  final String? versionField;

  /// Maximum size of the URL-encoded submission.
  final int maxBodyBytes;

  late final Set<String> _routeFields;
  late final Map<String, BrowserFormField> _editable;

  /// Adds the protected GET and POST to a normal Harpy router.
  void register(Router router) {
    final probe = path.replaceAll(_parameterPattern, 'harpy_parameter');
    if (router.routes.any(
      (route) => route.matches('GET', probe) || route.matches('POST', probe),
    )) {
      throw ArgumentError(
        'Browser form route conflicts with an existing route',
      );
    }
    router.match(['GET', 'POST'], path, handle);
  }

  /// Handles the browser equivalent of the declared operation.
  Future<shelf.Response> handle(Request request, Response _) async {
    final correlationId = newOperationCorrelationId();
    try {
      final isSubmit = request.method == 'POST';
      if (!isSubmit && request.method != 'GET') {
        throw OperationProblem(
          'browser.method_not_allowed',
          405,
          'Method not allowed',
        );
      }
      if (isSubmit) sessions.requireOrigin(request);
      final session = sessions.require(request);
      final context = OperationContext(session.principal, correlationId);
      final route = _routeValues(request);
      final action = _action(request);
      if (!isSubmit) {
        await operation.checkAccess(context);
        final record = await load(context, route);
        return _render(
          session,
          action,
          record,
          expectedVersion: _recordVersion(record),
        );
      }

      final type = request.contentType?.split(';').first.trim().toLowerCase();
      if (type != 'application/x-www-form-urlencoded') {
        throw OperationProblem(
          'browser.unsupported_media',
          415,
          'Expected URL-encoded form data',
        );
      }
      final form = await _readForm(request);
      sessions.requireCsrf(request, session, formToken: form[_csrf]);

      try {
        final payload = _submittedValues(route, form);
        await operation.invoke(
          payload,
          principal: session.principal,
          correlationId: correlationId,
        );
      } on OperationProblem catch (problem) {
        if (problem.status == 422 || problem.status == 409) {
          // Ensure safe redisplay only after authorizing the form and finding
          // its tenant-scoped record. Never redisplay hidden or sensitive data.
          await operation.checkAccess(context);
          final current = await load(context, route);
          return _render(
            session,
            action,
            form,
            problem: problem,
            expectedVersion: problem.status == 409
                ? _recordVersion(current)
                : _safeSubmittedVersion(form[_version]) ??
                      _recordVersion(current),
            current: problem.status == 409 ? current : null,
            submitted: true,
          );
        }
        rethrow;
      }
      return shelf.Response.seeOther(successPath ?? action, headers: _headers);
    } on OperationProblem catch (problem) {
      return operationProblemResponse(problem, correlationId);
    } on Object {
      return operationProblemResponse(
        OperationProblem('operation.failed', 500, 'Operation failed'),
        correlationId,
      );
    }
  }

  static bool _supportsScalar(OperationField? field, {bool required = false}) =>
      field != null &&
      (!required || (field.required && !field.nullable && !field.sensitive)) &&
      field.kind != OperationFieldKind.array &&
      field.kind != OperationFieldKind.object;

  String _action(Request request) {
    final location = request.uri.replace(query: '', fragment: '').path;
    if (!isLocalBrowserPath(location)) {
      throw OperationProblem(
        'browser.invalid_path',
        400,
        'Invalid browser form path',
      );
    }
    return location;
  }

  Map<String, Object?> _routeValues(Request request) {
    try {
      return {
        for (final key in _routeFields)
          key: operation.input.fields[key]!.parseText(request.params[key]!),
      };
    } on FormatException {
      throw OperationProblem(
        'browser.invalid_path',
        400,
        'Invalid browser form path',
      );
    }
  }

  // Supplied browser values cannot override values bound to the route.
  Map<String, Object?> _submittedValues(
    Map<String, Object?> route,
    Map<String, String> form,
  ) {
    final payload = Map<String, Object?>.of(route);
    final issues = <FieldIssue>[];
    if (form.keys.any(
      (key) =>
          key != _csrf &&
          !(key == _version && versionField != null) &&
          !_editable.containsKey(key) &&
          !(key.startsWith(_mode) &&
              _editable.containsKey(key.substring(_mode.length))),
    )) {
      issues.add(FieldIssue('field.unknown', ''));
    }
    if (versionField case final key?) {
      try {
        payload[key] = operation.input.fields[key]!.parseText(
          form[_version] ?? '',
        );
      } on FormatException {
        issues.add(FieldIssue('field.invalid_version', ''));
      }
    }
    for (final key in _editable.keys) {
      if (issues.length >= 24) break;
      final field = operation.input.fields[key]!;
      final value = form[key];
      final mode = form['$_mode$key'] ?? (value == null ? 'keep' : 'set');
      switch (mode) {
        case 'keep':
          break;
        case 'clear':
          if (field.nullable) {
            payload[key] = null;
          } else {
            issues.add(FieldIssue('field.null_not_allowed', '/$key'));
          }
        case 'set':
          if (value == null) {
            issues.add(FieldIssue('field.required', '/$key'));
            break;
          }
          try {
            payload[key] = field.parseText(value);
          } on FormatException {
            issues.add(FieldIssue('field.invalid_type', '/$key'));
          }
        default:
          issues.add(FieldIssue('field.invalid_mode', '/$key'));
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
    return payload;
  }

  Future<Map<String, String>> _readForm(Request request) async {
    try {
      final raw = await readOperationBody(request, maxBodyBytes);
      if (_invalidPercent.hasMatch(raw)) {
        throw const FormatException('Invalid escape');
      }
      final fields = <String, String>{};
      for (final pair in raw.split('&')) {
        if (pair.isEmpty) continue;
        final separator = pair.indexOf('=');
        if (separator < 0 || fields.length >= 260) {
          throw const FormatException('Invalid field count');
        }
        final key = Uri.decodeQueryComponent(pair.substring(0, separator));
        if (key.length > 100 || fields.containsKey(key)) {
          throw const FormatException('Ambiguous form field');
        }
        fields[key] = Uri.decodeQueryComponent(pair.substring(separator + 1));
      }
      return fields;
    } on FormatException {
      throw OperationProblem(
        'browser.malformed_form',
        400,
        'Invalid or ambiguous form data',
      );
    }
  }

  String? _safeSubmittedVersion(String? raw) {
    if (raw == null || raw.length > 16) return null;
    final value = int.tryParse(raw);
    if (value == null || value < 0 || value > 9007199254740991) return null;
    return value.toString();
  }

  String? _recordVersion(Map<String, Object?> record) {
    final key = versionField;
    if (key == null) return null;
    final value = record[key];
    if (value is! int || value < 0 || value > 9007199254740991) {
      throw OperationProblem('operation.failed', 500, 'Operation failed');
    }
    return value.toString();
  }

  static const _headers = {
    HttpHeaders.cacheControlHeader: 'no-store',
    'referrer-policy': 'no-referrer',
    'x-content-type-options': 'nosniff',
    'content-security-policy':
        "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'",
  };

  shelf.Response _render(
    BrowserSession session,
    String action,
    Map<String, Object?> values, {
    required String? expectedVersion,
    bool submitted = false,
    OperationProblem? problem,
    Map<String, Object?>? current,
  }) {
    final title = _escape(layout.title);
    final fieldIssues = <String, List<FieldIssue>>{};
    final out = StringBuffer('''
<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$title</title>
<style>
:root{color-scheme:${layout.theme.name};font:1rem system-ui}
main{max-width:64rem;margin:auto;padding:1rem}
fieldset{margin:1rem 0;padding:1rem}
.fields{display:grid;gap:1rem}
@media(min-width:48rem){.fields{grid-template-columns:repeat(${layout.columns},minmax(0,1fr))}}
label{display:block;margin-block:.25rem}
input,select,textarea,button{font:inherit;max-width:100%;box-sizing:border-box}
[aria-invalid=true]{outline:2px solid currentColor}
</style><main><h1>$title</h1>
''');
    if (problem != null) {
      out.write(
        '<section role="alert" tabindex="-1"><h2>${_escape(problem.title)}</h2><ul>',
      );
      for (final issue in problem.issues) {
        final key = issue.path.startsWith('/') ? issue.path.split('/')[1] : '';
        final config = _editable[key];
        if (config == null) {
          out.write('<li>${_issueText(issue.code)}</li>');
        } else {
          fieldIssues.putIfAbsent(key, () => []).add(issue);
          out.write(
            '<li><a href="#field-$key">${_escape(config.label)}: ${_issueText(issue.code)}</a></li>',
          );
        }
      }
      out.write('</ul></section>');
    }
    if (current != null) {
      out.write('<section><h2>Current saved values</h2><dl>');
      for (final config in _editable.values) {
        final value = _visibleValue(config, current[config.name]);
        if (value != '') {
          out.write(
            '<dt>${_escape(config.label)}</dt><dd>${_escape(value)}</dd>',
          );
        }
      }
      out.write(
        '</dl><p>Review your draft before submitting again.</p></section>',
      );
    }
    out
      ..write('<form method="post" action="${_escape(action)}">')
      ..write(
        '<input type="hidden" name="$_csrf" value="${_escape(session.csrfToken)}">',
      );
    if (expectedVersion != null) {
      out.write(
        '<input type="hidden" name="$_version" value="${_escape(expectedVersion)}">',
      );
    }
    for (final section in layout.sections) {
      out.write(
        '<fieldset><legend>${_escape(section.title)}</legend><div class="fields">',
      );
      for (final config in section.fields) {
        _renderField(
          out,
          config,
          values,
          submitted,
          fieldIssues[config.name] ?? [],
        );
      }
      out.write('</div></fieldset>');
    }
    final label = current == null ? 'Save changes' : 'Submit reviewed changes';
    out.write('<button type="submit">$label</button></form></main></html>');
    return shelf.Response(
      problem?.status ?? 200,
      body: out.toString(),
      headers: {
        ..._headers,
        HttpHeaders.contentTypeHeader: 'text/html; charset=utf-8',
      },
    );
  }

  void _renderField(
    StringBuffer out,
    BrowserFormField config,
    Map<String, Object?> values,
    bool submitted,
    List<FieldIssue> issues,
  ) {
    final key = config.name;
    final field = operation.input.fields[key]!;
    final id = 'field-$key';
    final value = _visibleValue(config, values[key]);
    final mode = submitted
        ? values['$_mode$key'] ?? (values.containsKey(key) ? 'set' : 'keep')
        : field.sensitive || field.kind == OperationFieldKind.attachment
        ? (field.required ? 'set' : 'keep')
        : 'set';
    final describedBy = [
      if (config.help != null) 'help-$key',
      if (issues.isNotEmpty) 'error-$key',
    ].join(' ');
    final attributes =
        'id="$id" name="$key"'
        '${describedBy.isEmpty ? '' : ' aria-describedby="$describedBy"'}'
        '${issues.isEmpty ? '' : ' aria-invalid="true"'}';
    out.write('<div><label for="$id">${_escape(config.label)}</label>');
    switch (config.control) {
      case FormControl.textarea:
        out.write('<textarea $attributes>${_escape(value)}</textarea>');
      case FormControl.password:
        out.write(
          '<input $attributes type="password" autocomplete="new-password">',
        );
      case FormControl.email:
        out.write(
          '<input $attributes type="text" inputmode="email" value="${_escape(value)}">',
        );
      case FormControl.automatic:
        if (field.kind == OperationFieldKind.boolean ||
            field.kind == OperationFieldKind.enumeration) {
          final options = field.kind == OperationFieldKind.boolean
              ? const ['true', 'false']
              : field.values;
          final emptySelected = options.contains(value) ? '' : ' selected';
          out.write(
            '<select $attributes><option value="" disabled$emptySelected>Choose a value</option>',
          );
          for (final item in options) {
            final selected = item == value ? ' selected' : '';
            out.write(
              '<option value="${_escape(item)}"$selected>${_escape(item)}</option>',
            );
          }
          out.write('</select>');
        } else {
          final type = field.sensitive
              ? 'password'
              : field.kind == OperationFieldKind.date
              ? 'date'
              : 'text';
          out.write(
            '<input $attributes type="$type" value="${_escape(value)}">',
          );
        }
    }
    if (!field.required || field.nullable) {
      out.write(
        '<label for="mode-$key">Update ${_escape(config.label)}</label>'
        ' <select id="mode-$key" name="$_mode$key">',
      );
      final choices = {
        'set': 'Use entered value',
        if (!field.required) 'keep': 'Leave unchanged',
        if (field.nullable) 'clear': 'Clear value',
      };
      for (final entry in choices.entries) {
        final selected = entry.key == mode ? ' selected' : '';
        out.write(
          '<option value="${entry.key}"$selected>${entry.value}</option>',
        );
      }
      out.write('</select>');
    }
    if (config.help case final help?) {
      out.write('<p id="help-$key">${_escape(help)}</p>');
    }
    if (issues.isNotEmpty) {
      out.write('<ul id="error-$key">');
      for (final issue in issues) {
        out.write('<li>${_issueText(issue.code)}</li>');
      }
      out.write('</ul>');
    }
    out.write('</div>');
  }

  String _visibleValue(BrowserFormField config, Object? value) {
    final field = operation.input.fields[config.name]!;
    if (field.sensitive ||
        field.kind == OperationFieldKind.attachment ||
        config.control == FormControl.password ||
        (value is! String && value is! num && value is! bool)) {
      return '';
    }
    return value.toString();
  }

  static String _escape(String value) => _html.convert(value);

  static String _issueText(String code) => switch (code) {
    'field.unknown' =>
      'This request contains a field the form does not accept.',
    'field.required' => 'Enter a value.',
    'field.too_short' => 'Enter a longer value.',
    'field.too_long' => 'Enter a shorter value.',
    'field.invalid_version' => 'Reload the form to obtain the current version.',
    _ => 'Check the entered value.',
  };
}
