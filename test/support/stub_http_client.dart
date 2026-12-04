import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Captures HTTPS requests without performing network I/O.
final class StubHttpClient implements HttpClient {
  StubHttpClient({
    this.statusCode = HttpStatus.ok,
    this.responseBody = '',
    this.contentType,
  });

  final int statusCode;
  final String responseBody;
  final ContentType? contentType;
  final requests =
      <
        ({
          Uri url,
          bool followRedirects,
          ContentType? contentType,
          Map<String, Object> headers,
          String body,
        })
      >[];
  bool closed = false;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> postUrl(Uri url) async => _Request((request) {
    requests.add((
      url: url,
      followRedirects: request.followRedirects,
      contentType: request.headers.contentType,
      headers: Map.unmodifiable(request.headers.values),
      body: request._body.toString(),
    ));
    return _Response(statusCode, responseBody, contentType);
  });

  @override
  void close({bool force = false}) => closed = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Request implements HttpClientRequest {
  _Request(this._onClose);

  final HttpClientResponse Function(_Request) _onClose;
  final _body = StringBuffer();

  @override
  final _Headers headers = _Headers();

  @override
  bool followRedirects = true;

  @override
  Future<HttpClientResponse> close() async => _onClose(this);

  @override
  void write(Object? object) => _body.write(object);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Headers implements HttpHeaders {
  final values = <String, Object>{};

  @override
  ContentType? contentType;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, this._body, ContentType? contentType) {
    headers.contentType = contentType;
  }

  final String _body;

  @override
  final int statusCode;

  @override
  final _Headers headers = _Headers();

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(utf8.encode(_body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
