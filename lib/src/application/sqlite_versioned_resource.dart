import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/security/verified_principal.dart';
import 'package:sqlite3/sqlite3.dart';

/// Checks resource-specific authorization using the currently scoped record.
typedef CanEditResource =
    bool Function(VerifiedPrincipal principal, Map<String, Object?> record);

/// Applies a tenant-scoped SQLite edit under an optimistic version predicate.
///
/// Define a UNIQUE or PRIMARY KEY over the resource identity before using this
/// helper. Database constraints remain responsible for concurrent invariants.
final class SqliteVersionedResource {
  /// Configures an existing table and the only columns that edits may change.
  SqliteVersionedResource({
    required this.database,
    required this.table,
    required Iterable<String> editableColumns,
    required this.canEdit,
    this.idColumn = 'id',
    this.tenantColumn = 'tenant_id',
    this.versionColumn = 'version',
  }) : editableColumns = Set.unmodifiable(editableColumns) {
    final identifiers = [
      idColumn,
      tenantColumn,
      versionColumn,
      ...this.editableColumns,
    ];
    final unique = identifiers.map((name) => name.toLowerCase()).toSet();
    if (unique.length != identifiers.length ||
        this.editableColumns.isEmpty ||
        [table, ...identifiers].any((name) => !_identifier.hasMatch(name))) {
      throw ArgumentError('Invalid scoped SQLite resource declaration');
    }
  }

  /// Connection to the SQLite application database.
  final Database database;

  /// Declared resource table.
  final String table;

  /// Unique resource identifier column.
  final String idColumn;

  /// Tenant partition column.
  final String tenantColumn;

  /// Required nonnegative integer version column.
  final String versionColumn;

  /// Allowlist of values exposed to the operation's editable input.
  final Set<String> editableColumns;

  /// Application-specific policy applied to loads and updates in this helper.
  final CanEditResource canEdit;

  static final _identifier = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$');
  static const _maxVersion = 9007199254740990;

  static String _quote(String identifier) => '"$identifier"';

  /// Returns only the scoped fields needed for the declared edit.
  Map<String, Object?> load(VerifiedPrincipal principal, Object id) {
    final columns = [
      idColumn,
      versionColumn,
      ...editableColumns,
    ].map(_quote).join(', ');
    final rows = database.select(
      'SELECT $columns FROM ${_quote(table)} '
      'WHERE ${_quote(idColumn)} = ? AND ${_quote(tenantColumn)} = ? LIMIT 2',
      [id, principal.tenantId],
    );
    if (rows.isEmpty) _notFound();
    if (rows.length != 1) throw StateError('Resource identity is not unique');
    final row = Map<String, Object?>.unmodifiable(rows.single);
    if (!canEdit(principal, row)) _notFound();
    return row;
  }

  /// Updates only declared columns and returns the resulting authorized view.
  ///
  /// [values] preserves absence and explicit null. A caller maps only typed
  /// editable operation values into this method. The current row is checked
  /// inside the write transaction before enforcing the expected version.
  Map<String, Object?> update(
    VerifiedPrincipal principal,
    Object id, {
    required int expectedVersion,
    required Map<String, Object?> values,
  }) {
    if (expectedVersion < 0 ||
        expectedVersion > _maxVersion ||
        values.keys.any((key) => !editableColumns.contains(key))) {
      throw OperationProblem(
        'operation.invalid_input',
        422,
        'Operation input is invalid',
      );
    }

    database.execute('BEGIN IMMEDIATE');
    try {
      final old = load(principal, id);
      if (old[versionColumn] != expectedVersion) _staleVersion();
      final changes = [for (final key in values.keys) '${_quote(key)} = ?'];
      database.execute(
        'UPDATE ${_quote(table)} SET '
        '${[...changes, '${_quote(versionColumn)} = ?'].join(', ')} '
        'WHERE ${_quote(idColumn)} = ? AND ${_quote(tenantColumn)} = ? '
        'AND ${_quote(versionColumn)} = ?',
        [
          ...values.values,
          expectedVersion + 1,
          id,
          principal.tenantId,
          expectedVersion,
        ],
      );
      if (database.updatedRows != 1) _staleVersion();
      final updated = load(principal, id);
      database.execute('COMMIT');
      return updated;
    } on Object catch (failure) {
      database.execute('ROLLBACK');
      if (failure is SqliteException &&
          const {
            SqlExtendedError.SQLITE_CONSTRAINT_UNIQUE,
            SqlExtendedError.SQLITE_CONSTRAINT_PRIMARYKEY,
          }.contains(failure.extendedResultCode)) {
        throw OperationProblem(
          'resource.constraint_conflict',
          409,
          'Resource conflicts with an existing record',
        );
      }
      rethrow;
    }
  }

  Never _notFound() =>
      throw OperationProblem('resource.not_found', 404, 'Resource not found');

  Never _staleVersion() => throw OperationProblem(
    'resource.stale_version',
    409,
    'Resource version changed',
  );
}
