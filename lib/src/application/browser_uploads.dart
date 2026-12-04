import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:harpy/src/application/browser_identity.dart';
import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/application/operation_http.dart';
import 'package:harpy/src/http/request.dart';
import 'package:harpy/src/http/response.dart';
import 'package:harpy/src/security/verified_principal.dart';
import 'package:mime/mime.dart';
import 'package:shelf/shelf.dart' as shelf;

/// A type-detected and scanned attachment in a private staging directory.
final class StagedAttachment {
  StagedAttachment._(this.handle, this.contentType, this.size, this._file);

  /// Opaque handle exposed to the authorized browser and operation.
  final String handle;

  /// Server-detected media type.
  final String contentType;

  /// Content length in bytes.
  final int size;

  final File _file;

  /// Reads bytes for a trusted application service that resolved this handle.
  Stream<List<int>> read() => _file.openRead();
}

/// Required application malware/content policy for one detected file.
typedef ScanUpload = FutureOr<bool> Function(File file, String mediaType);

/// Determines media type from file bytes using a trusted content parser.
typedef DetectUploadType = String? Function(List<int> prefix);

/// Checks operation-level policy before the endpoint accepts file parts.
typedef AuthorizeStaging = FutureOr<bool> Function(OperationContext context);

/// Process-local metadata and a private filesystem quarantine for staged files.
final class BrowserUploadStore {
  BrowserUploadStore._(
    this._directory,
    this.allowedTypes,
    this.scan,
    this.detect,
    this.maxFileBytes,
    this.maxTenantBytes,
    this.maxFiles,
    this.retention,
    this._clock,
  );

  /// Creates an exclusive staging directory under an application-private root.
  ///
  /// Keep [privateRoot] outside all static file servers. Handles expire on
  /// process restart. Use a private volume and remove orphaned per-process
  /// staging directories on startup after confirming their owner has exited.
  static Future<BrowserUploadStore> open({
    required Directory privateRoot,
    required Iterable<String> allowedTypes,
    required ScanUpload scan,
    DetectUploadType? detect,
    int maxFileBytes = 5 * 1024 * 1024,
    int maxTenantBytes = 20 * 1024 * 1024,
    int maxFiles = 128,
    Duration retention = const Duration(hours: 1),
    DateTime Function()? clock,
  }) async {
    final media = allowedTypes.toSet();
    if (media.isEmpty ||
        media.any((type) => !_mime.hasMatch(type)) ||
        maxFileBytes < 1 ||
        maxFileBytes > (128 * 1024 * 1024) ||
        maxTenantBytes < maxFileBytes ||
        maxFiles < 1 ||
        retention <= Duration.zero) {
      throw ArgumentError('Invalid upload quarantine policy');
    }
    final root = await privateRoot.resolveSymbolicLinks();
    final directory = await Directory(root).createTemp('harpy-uploads-');
    return BrowserUploadStore._(
      directory,
      Set.unmodifiable(media),
      scan,
      detect ?? _detectMime,
      maxFileBytes,
      maxTenantBytes,
      maxFiles,
      retention,
      clock ?? DateTime.now,
    );
  }

  static final _mime = RegExp(r'^[a-z0-9][a-z0-9.+-]*/[a-z0-9][a-z0-9.+-]*$');
  static String? _detectMime(List<int> prefix) =>
      lookupMimeType('upload', headerBytes: prefix);

  static final _scope = RegExp(r'^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*){0,5}$');

  final Directory _directory;
  final DateTime Function() _clock;
  final _entries = <String, _UploadEntry>{};
  var _closed = false;

  /// Exact supported media types, matched against the detected file.
  final Set<String> allowedTypes;

  /// Required application scan, run before any handle is accepted.
  final ScanUpload scan;

  /// File-type detection using bounded prefix bytes.
  final DetectUploadType detect;

  /// Maximum bytes in a single file part.
  final int maxFileBytes;

  /// Maximum bytes reserved or retained by each tenant in this process.
  final int maxTenantBytes;

  /// Maximum retained files and in-flight reservations in this process.
  final int maxFiles;

  /// Lifetime of a staged handle.
  final Duration retention;

  /// Resolves only an accepted upload belonging to this owner and operation.
  ///
  /// Recheck record authorization and attach the reference in application
  /// persistence. The quarantine path is unavailable to the caller.
  StagedAttachment requireAttachment(
    String handle, {
    required VerifiedPrincipal principal,
    required String operation,
  }) {
    final entry = _entries[handle];
    if (entry == null ||
        entry.principal.tenantId != principal.tenantId ||
        entry.principal.issuer != principal.issuer ||
        entry.principal.subject != principal.subject ||
        entry.operation != operation ||
        !entry.expiry.isAfter(_clock()) ||
        entry.accepted == null ||
        _closed) {
      throw _unavailableUpload();
    }
    return entry.accepted!;
  }

  Future<StagedAttachment> _stage(
    Stream<List<int>> body, {
    required VerifiedPrincipal principal,
    required String operation,
    required String declaredType,
  }) async {
    if (_closed) throw StateError('Upload store is closed');
    if (!allowedTypes.contains(declaredType)) throw _rejectUpload();
    await cleanup();
    final tenantReservation = _entries.values
        .where((entry) => entry.principal.tenantId == principal.tenantId)
        .fold(0, (total, entry) => total + entry.reservedBytes);
    if (_closed ||
        _entries.length >= maxFiles ||
        tenantReservation + maxFileBytes > maxTenantBytes) {
      throw OperationProblem(
        'upload.capacity',
        413,
        'Upload staging limit reached',
      );
    }

    final handle = newOperationCorrelationId();
    final file = File('${_directory.path}${Platform.pathSeparator}$handle');
    final entry = _UploadEntry(
      file,
      principal,
      operation,
      _clock().add(retention),
      maxFileBytes,
    );
    _entries[handle] = entry;

    try {
      final writer = await file.open(mode: FileMode.write);
      var bytes = 0;
      final prefix = <int>[];
      try {
        await for (final chunk in body) {
          if (chunk.length > maxFileBytes - bytes) throw _uploadTooLarge();
          bytes += chunk.length;
          if (prefix.length < 512) {
            prefix.addAll(chunk.take(512 - prefix.length));
          }
          await writer.writeFrom(chunk);
        }
      } finally {
        await writer.close();
      }

      final detected = detect(prefix);
      if (bytes == 0 ||
          detected != declaredType ||
          !await scan(file, declaredType) ||
          !entry.expiry.isAfter(_clock()) ||
          _closed) {
        throw _rejectUpload();
      }
      final attachment = StagedAttachment._(handle, declaredType, bytes, file);
      entry
        ..accepted = attachment
        ..reservedBytes = bytes
        ..writing = false;
      return attachment;
    } on Object {
      await _discard(handle);
      rethrow;
    }
  }

  Future<void> _discard(String handle) async {
    final entry = _entries[handle];
    if (entry == null) return;
    entry
      ..accepted = null
      ..writing = false
      ..discarding = true;
    try {
      if (entry.file.existsSync()) await entry.file.delete();
      _entries.remove(handle);
    } on FileSystemException {
      // Keep the quota reserved until a later cleanup succeeds.
      entry.discarding = false;
    }
  }

  /// Removes expired uploads and retries deletion of rejected data.
  Future<void> cleanup() async {
    final now = _clock();
    final removed = [
      for (final MapEntry(:key, :value) in _entries.entries)
        if (!value.writing &&
            !value.discarding &&
            (value.accepted == null || !value.expiry.isAfter(now)))
          key,
    ];
    for (final key in removed) {
      if (_entries[key]?.discarding ?? true) continue;
      await _discard(key);
    }
  }

  /// Revokes all handles and removes this instance's quarantine directory.
  ///
  /// Shut down the HTTP listener and wait for uploads before calling close.
  Future<void> close() async {
    _closed = true;
    _entries.clear();
    if (_directory.existsSync()) await _directory.delete(recursive: true);
  }
}

final class _UploadEntry {
  _UploadEntry(
    this.file,
    this.principal,
    this.operation,
    this.expiry,
    this.reservedBytes,
  );

  final File file;
  final VerifiedPrincipal principal;
  final String operation;
  final DateTime expiry;
  int reservedBytes;
  bool writing = true;
  bool discarding = false;
  StagedAttachment? accepted;
}

/// Protected multipart endpoint that stages files for an explicit operation.
final class BrowserUploadEndpoint {
  /// Configures body and part limits. The first field must be CSRF if no header
  /// is provided. All other parts must be named `file`.
  BrowserUploadEndpoint({
    required this.sessions,
    required this.store,
    required this.operation,
    required this.authorize,
    this.maxRequestBytes = 10 * 1024 * 1024,
    this.maxFileCount = 3,
    this.idleTimeout = const Duration(seconds: 15),
  }) {
    if (!BrowserUploadStore._scope.hasMatch(operation) ||
        maxRequestBytes < 1 ||
        maxRequestBytes > 256 * 1024 * 1024 ||
        maxFileCount < 1 ||
        maxFileCount > 16 ||
        idleTimeout <= Duration.zero) {
      throw ArgumentError('Invalid upload endpoint policy');
    }
  }

  /// Authenticator for the browser's tenant-scoped session.
  final BrowserSessions sessions;

  /// Filesystem quarantine and validated handle registry.
  final BrowserUploadStore store;

  /// Operation scope assigned to staged attachments.
  final String operation;

  /// Application authorization before file ingestion.
  final AuthorizeStaging authorize;

  /// Total raw multipart bytes including headers and boundaries.
  final int maxRequestBytes;

  /// Maximum files in a single multipart request.
  final int maxFileCount;

  /// Maximum idle interval while reading a request.
  final Duration idleTimeout;

  static final _boundary = RegExp(r"^[A-Za-z0-9'()+_,./:=? -]{1,70}$");

  /// Suitable for a dedicated Harpy POST route.
  Future<shelf.Response> handle(Request request, Response response) async {
    final correlationId = newOperationCorrelationId();
    final handles = <StagedAttachment>[];
    _MultipartReader? reader;
    try {
      if (request.method != 'POST') {
        throw OperationProblem(
          'upload.method_not_allowed',
          405,
          'Method not allowed',
        );
      }
      sessions.requireOrigin(request);
      final session = sessions.require(request);
      final context = OperationContext(session.principal, correlationId);
      final type = ContentType.parse(request.contentType ?? '');
      final boundary = type.parameters['boundary'];
      if (type.mimeType != 'multipart/form-data' ||
          boundary == null ||
          !_boundary.hasMatch(boundary) ||
          boundary.endsWith(' ')) {
        throw OperationProblem(
          'upload.unsupported_media',
          415,
          'Expected multipart form data',
        );
      }
      final declared = int.tryParse(
        request.headers[HttpHeaders.contentLengthHeader] ?? '',
      );
      if (declared != null && declared > maxRequestBytes) {
        throw _uploadTooLarge();
      }

      var verified = request.headers.containsKey('x-csrf-token');
      if (verified) {
        sessions.requireCsrf(request, session);
        await _authorize(context);
      }
      reader = _MultipartReader(
        request.read(),
        boundary,
        maxRequestBytes,
        idleTimeout,
      );
      await reader.begin();
      while (!reader.finished) {
        final headers = await reader.headers();
        final part = reader.content();
        final disposition = HeaderValue.parse(
          headers['content-disposition'] ?? '',
        );
        final name = disposition.parameters['name'];
        final filename = disposition.parameters['filename'];
        if (disposition.value.toLowerCase() != 'form-data') {
          throw _malformedUpload();
        }
        if (!verified) {
          // Verify the initial token before passing a single file byte to disk.
          if (name != '__csrf' || filename != null) {
            throw OperationProblem(
              'browser.request_forbidden',
              403,
              'Browser request forbidden',
            );
          }
          final value = <int>[];
          await for (final chunk in part) {
            if (chunk.length > 256 - value.length) throw _malformedUpload();
            value.addAll(chunk);
          }
          sessions.requireCsrf(request, session, formToken: utf8.decode(value));
          await _authorize(context);
          verified = true;
          continue;
        }
        if (name != 'file' ||
            filename == null ||
            filename.isEmpty ||
            headers.containsKey('content-transfer-encoding')) {
          throw _malformedUpload();
        }
        if (handles.length >= maxFileCount) throw _uploadTooLarge();
        final declaredType = ContentType.parse(
          headers['content-type'] ?? '',
        ).mimeType;
        handles.add(
          await store._stage(
            part,
            principal: session.principal,
            operation: operation,
            declaredType: declaredType,
          ),
        );
      }
      await reader.finish();
      if (!verified || handles.isEmpty) throw _malformedUpload();
      return response.header('cache-control', 'no-store').created({
        'attachments': [
          for (final file in handles)
            {
              'handle': file.handle,
              'contentType': file.contentType,
              'size': file.size,
            },
        ],
      });
    } on OperationProblem catch (problem) {
      await _discard(handles);
      return operationProblemResponse(problem, correlationId);
    } on TimeoutException {
      await _discard(handles);
      return operationProblemResponse(
        OperationProblem(
          'upload.request_timeout',
          408,
          'Upload request timed out',
        ),
        correlationId,
      );
    } on FormatException {
      await _discard(handles);
      return operationProblemResponse(_malformedUpload(), correlationId);
    } on Object {
      await _discard(handles);
      return operationProblemResponse(
        OperationProblem('upload.failed', 500, 'Upload staging failed'),
        correlationId,
      );
    } finally {
      await reader?.close();
    }
  }

  Future<void> _authorize(OperationContext context) async {
    if (!await authorize(context)) {
      throw OperationProblem('operation.denied', 403, 'Operation forbidden');
    }
  }

  Future<void> _discard(List<StagedAttachment> handles) async {
    for (final attachment in handles) {
      await store._discard(attachment.handle);
    }
  }
}

OperationProblem _uploadTooLarge() =>
    OperationProblem('upload.too_large', 413, 'Upload exceeds its limit');
OperationProblem _rejectUpload() => OperationProblem(
  'upload.rejected',
  422,
  'Upload rejected by content policy',
);
OperationProblem _malformedUpload() =>
    OperationProblem('upload.malformed', 400, 'Invalid multipart upload');
OperationProblem _unavailableUpload() =>
    OperationProblem('upload.unavailable', 404, 'Upload not available');

// Reads the specific multipart/form-data framing sent by browser forms.
// Keep control data bounded and allow only one part to be active at a time.
final class _MultipartReader {
  _MultipartReader(
    Stream<List<int>> source,
    String boundary,
    this._limit,
    this._idle,
  ) : _input = StreamIterator(source),
      _first = ascii.encode('--$boundary\r\n'),
      _boundary = ascii.encode('\r\n--$boundary');

  final StreamIterator<List<int>> _input;
  final int _limit;
  final Duration _idle;
  final List<int> _first;
  final List<int> _boundary;
  final _elapsed = Stopwatch()..start();

  static const _maxDuration = Duration(minutes: 2);
  static const _headerLimit = 8192;
  static const _maxHeaders = 24;
  static const _lineEnd = [13, 10];
  static const _last = [45, 45];
  static final _headerName = RegExp(r'^[a-zA-Z0-9-]{1,64}$');
  static final _badHeader = RegExp(r'[\x00-\x08\x0a-\x1f\x7f]');

  var _buffer = <int>[];
  var _start = 0;
  var _bytes = 0;
  var _eof = false;
  bool finished = false;

  Future<void> begin() async {
    await _need(_first.length);
    if (!_matches(_start, _first)) throw _malformedUpload();
    _start += _first.length;
  }

  Future<Map<String, String>> headers() async {
    var bytes = 0;
    final values = <String, String>{};
    while (true) {
      final line = await _readLine(_headerLimit - bytes);
      bytes += line.length + 2;
      if (line.isEmpty) return values;
      final separator = line.indexOf(':');
      if (separator <= 0 ||
          values.length == _maxHeaders ||
          _badHeader.hasMatch(line)) {
        throw _malformedUpload();
      }
      final name = line.substring(0, separator).toLowerCase();
      if (!_headerName.hasMatch(name) || values.containsKey(name)) {
        throw _malformedUpload();
      }
      values[name] = line.substring(separator + 1).trim();
    }
  }

  Future<String> _readLine(int remaining) async {
    while (true) {
      final index = _find(_lineEnd);
      if (index != -1 && index - _start + 2 <= remaining) {
        final line = latin1.decode(_buffer.sublist(_start, index));
        _start = index + 2;
        return line;
      }
      if (_available >= remaining || !await _fill()) throw _malformedUpload();
    }
  }

  Stream<List<int>> content() async* {
    while (true) {
      final index = _find(_boundary);
      if (index != -1) {
        final before = index - _start;
        await _need(before + _boundary.length + 2);
        final after = _start + before + _boundary.length;
        final isLast = _matches(after, _last);
        if (isLast || _matches(after, _lineEnd)) {
          if (before != 0) yield _take(before);
          _start += _boundary.length + 2;
          finished = isLast;
          return;
        }
        // A delimiter prefix without a framing suffix is file data.
        yield _take(before + 1);
        continue;
      }

      final safeLength = _available - _boundary.length + 1;
      if (safeLength > 0) yield _take(safeLength);
      if (!await _fill()) throw _malformedUpload();
    }
  }

  Future<void> finish() async {
    await _need(_lineEnd.length);
    if (!_matches(_start, _lineEnd)) throw _malformedUpload();
    _start += _lineEnd.length;
    while (_available == 0 && await _fill()) {
      // Consume zero-length stream chunks and fully enforce the byte limit.
    }
    if (_available != 0) throw _malformedUpload();
  }

  Future<void> close() => _input.cancel();

  int get _available => _buffer.length - _start;

  Future<void> _need(int length) async {
    while (_available < length) {
      if (!await _fill()) throw _malformedUpload();
    }
  }

  Future<bool> _fill() async {
    if (_eof) return false;
    final remaining = _maxDuration - _elapsed.elapsed;
    if (remaining <= Duration.zero) {
      throw TimeoutException('Upload request timed out');
    }
    final timeout = remaining < _idle ? remaining : _idle;
    if (!await _input.moveNext().timeout(timeout)) {
      _eof = true;
      return false;
    }
    final chunk = _input.current;
    if (chunk.length > _limit - _bytes) throw _uploadTooLarge();
    _bytes += chunk.length;
    _buffer = [..._buffer.skip(_start), ...chunk];
    _start = 0;
    return true;
  }

  List<int> _take(int length) {
    final bytes = _buffer.sublist(_start, _start + length);
    _start += length;
    return bytes;
  }

  int _find(List<int> marker) {
    for (var index = _start; index <= _buffer.length - marker.length; index++) {
      if (_matches(index, marker)) return index;
    }
    return -1;
  }

  bool _matches(int offset, List<int> marker) {
    for (var index = 0; index < marker.length; index++) {
      if (_buffer[offset + index] != marker[index]) return false;
    }
    return true;
  }
}
