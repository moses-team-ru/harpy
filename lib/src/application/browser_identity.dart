import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:harpy/src/application/operation_contract.dart';
import 'package:harpy/src/application/operation_http.dart';
import 'package:harpy/src/http/request.dart';
import 'package:harpy/src/routing/router.dart';
import 'package:harpy/src/security/verified_principal.dart';
import 'package:shelf/shelf.dart' as shelf;

final _random = Random.secure();

String _secret() => base64Url
    .encode(List<int>.generate(32, (_) => _random.nextInt(256)))
    .replaceAll('=', '');

bool _matchesSecret(String expected, String received) {
  if (expected.length != received.length) return false;
  var mismatch = 0;
  for (var index = 0; index < expected.length; index++) {
    mismatch |= expected.codeUnitAt(index) ^ received.codeUnitAt(index);
  }
  return mismatch == 0;
}

String? _readCookie(Request request, String name) {
  final cookie = request.headers[HttpHeaders.cookieHeader];
  if (cookie == null || cookie.length > 8192) return null;
  String? result;
  for (final part in cookie.split(';')) {
    final pair = part.trim();
    if (!pair.startsWith('$name=')) continue;
    if (result != null) return null;
    result = pair.substring(name.length + 1);
  }
  return result;
}

OperationProblem _authenticationRequired() => OperationProblem(
  'operation.unauthenticated',
  401,
  'Authentication required',
);
OperationProblem _requestForbidden() => OperationProblem(
  'browser.request_forbidden',
  403,
  'Browser request forbidden',
);

/// A verified browser session issued by [BrowserSessions].
final class BrowserSession {
  BrowserSession._(
    this._id,
    this.principal,
    this.csrfToken,
    this._expires,
    this._lastSeen,
  );

  final String _id;
  final DateTime _expires;
  DateTime _lastSeen;

  /// Principal resolved from a trusted authority and membership mapping.
  final VerifiedPrincipal principal;

  /// Session-bound token for unsafe browser requests.
  final String csrfToken;
}

/// Bounded server-side sessions for a single Harpy process.
///
/// Session identities are kept in memory and are revoked on process restart.
final class BrowserSessions {
  /// Configures a strict same-origin cookie-authenticated browser.
  BrowserSessions({
    required this.origin,
    this.lifetime = const Duration(hours: 8),
    this.idleTimeout = const Duration(minutes: 45),
    this.maxSessions = 2048,
    this.secure = true,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now {
    final scheme = secure ? 'https' : 'http';
    if (origin.scheme != scheme ||
        origin.host.isEmpty ||
        origin.userInfo.isNotEmpty ||
        (origin.path.isNotEmpty && origin.path != '/') ||
        origin.hasQuery ||
        origin.hasFragment ||
        (!secure &&
            !const ['localhost', '127.0.0.1', '::1'].contains(origin.host)) ||
        lifetime.inSeconds < 1 ||
        idleTimeout.inSeconds < 1 ||
        idleTimeout > lifetime ||
        maxSessions < 1) {
      throw ArgumentError('Invalid browser session configuration');
    }
  }

  /// Trusted canonical origin for unsafe browser requests.
  final Uri origin;

  /// Absolute session lifetime.
  final Duration lifetime;

  /// Session inactivity limit.
  final Duration idleTimeout;

  /// Number of concurrently retained sessions.
  final int maxSessions;

  /// Secure host-only cookies, with loopback HTTP available for development.
  final bool secure;

  final DateTime Function() _clock;
  final _sessions = <String, BrowserSession>{};

  String get _cookieName =>
      secure ? '__Host-harpy-session' : 'harpy-dev-session';
  String get _loginCookieName =>
      secure ? '__Host-harpy-login' : 'harpy-dev-login';

  /// Rotates the old cookie and creates a session after sign-in or elevation.
  BrowserSession rotate(Request request, VerifiedPrincipal principal) {
    requireTransport(request);
    final now = _clock();
    _sessions.removeWhere((_, session) => _expired(session, now));
    final previous = _readCookie(request, _cookieName);
    if (previous != null) _sessions.remove(previous);
    if (_sessions.length >= maxSessions) {
      throw OperationProblem(
        'browser.session_capacity',
        503,
        'Session capacity reached',
      );
    }
    final session = BrowserSession._(
      _secret(),
      principal,
      _secret(),
      now.add(lifetime),
      now,
    );
    _sessions[session._id] = session;
    return session;
  }

  /// Authenticates a browser request and updates session activity.
  BrowserSession require(Request request) {
    requireTransport(request);
    final id = _readCookie(request, _cookieName);
    final session = _sessions[id];
    final now = _clock();
    if (session == null || _expired(session, now)) {
      _sessions.remove(id);
      throw _authenticationRequired();
    }
    session._lastSeen = now;
    return session;
  }

  bool _expired(BrowserSession session, DateTime now) =>
      !session._expires.isAfter(now) ||
      !session._lastSeen.add(idleTimeout).isAfter(now);

  /// Requires the configured origin on the trusted HTTP listener.
  void requireTransport(Request request) {
    if (request.uri.origin != origin.origin) throw _requestForbidden();
  }

  /// Verifies the configured Origin, rejecting ambiguous or absent origins.
  void requireOrigin(Request request) {
    requireTransport(request);
    if (request.headers['origin'] != origin.origin) {
      throw _requestForbidden();
    }
  }

  /// Verifies the session-bound token from a header or bounded form field.
  void requireCsrf(
    Request request,
    BrowserSession session, {
    String? formToken,
  }) {
    final headerToken = request.headers['x-csrf-token'];
    if (headerToken != null &&
        formToken != null &&
        !_matchesSecret(headerToken, formToken)) {
      throw _requestForbidden();
    }
    final token = headerToken ?? formToken;
    if (token == null || !_matchesSecret(session.csrfToken, token)) {
      throw _requestForbidden();
    }
  }

  /// Creates the Set-Cookie value for a rotated session.
  String sessionCookie(BrowserSession session) =>
      _cookie(_cookieName, session._id, lifetime.inSeconds);

  /// Revokes an active session after a protected POST and clears its cookie.
  String logout(Request request, {String? formToken}) {
    if (request.method != 'POST') throw _requestForbidden();
    requireOrigin(request);
    final session = require(request);
    requireCsrf(request, session, formToken: formToken);
    _sessions.remove(session._id);
    return _cookie(_cookieName, '', 0);
  }

  String _cookie(String name, String value, int age) =>
      '$name=$value; Path=/; HttpOnly; SameSite=Lax; Max-Age=$age'
      '${secure ? '; Secure' : ''}';
}

/// ID token claims returned after verification by a configured OIDC library.
final class VerifiedOidcIdentity {
  /// Constructs the identity using authenticated token claims.
  VerifiedOidcIdentity({
    required this.issuer,
    required this.subject,
    required Iterable<String> audience,
    required this.nonce,
    required this.expiresAt,
    required this.issuedAt,
    this.authorizedParty,
  }) : audience = Set.unmodifiable(audience);

  /// Verified issuer.
  final String issuer;

  /// Verified OIDC subject.
  final String subject;

  /// Verified audiences.
  final Set<String> audience;

  /// Nonce carried in the ID token.
  final String nonce;

  /// Expiry from the signed token.
  final DateTime expiresAt;

  /// Issue time from the signed token.
  final DateTime issuedAt;

  /// Authorized party when provided by the issuer.
  final String? authorizedParty;
}

/// Uses the pinned provider's token endpoint with the supplied PKCE verifier.
///
/// The adapter MUST verify the returned ID token signature against the
/// provider's trusted keys and the configured algorithm policy before returning
/// [VerifiedOidcIdentity]. A plain JWT decoder cannot serve as this adapter.
typedef OidcCodeExchange =
    Future<VerifiedOidcIdentity?> Function({
      required String code,
      required String verifier,
      required Uri redirectUri,
    });

/// Resolves current membership and grants for an authenticated subject.
typedef OidcMembershipResolver =
    FutureOr<VerifiedPrincipal?> Function(VerifiedOidcIdentity identity);

/// Bounded, browser-bound OAuth Authorization Code with PKCE sign-in.
final class OidcBrowserSignIn {
  /// Wires a trusted provider and signature-verifying exchange adapter.
  OidcBrowserSignIn({
    required this.sessions,
    required this.issuer,
    required this.authorizationEndpoint,
    required this.clientId,
    required this.redirectUri,
    required this.exchange,
    required this.resolveMembership,
    this.attemptLifetime = const Duration(minutes: 5),
    this.maxPending = 256,
  }) {
    final issuerUri = Uri.tryParse(issuer);
    if (issuerUri == null ||
        !_trustedEndpoint(issuerUri) ||
        issuerUri.hasQuery ||
        !_trustedEndpoint(authorizationEndpoint) ||
        authorizationEndpoint.hasQuery ||
        redirectUri.origin != sessions.origin.origin ||
        redirectUri.userInfo.isNotEmpty ||
        redirectUri.hasQuery ||
        redirectUri.hasFragment ||
        redirectUri.path.isEmpty ||
        clientId.isEmpty ||
        attemptLifetime.inSeconds < 1 ||
        attemptLifetime > const Duration(minutes: 15) ||
        maxPending < 1) {
      throw ArgumentError('Invalid trusted OIDC configuration');
    }
  }

  /// Cookie and session manager.
  final BrowserSessions sessions;

  /// Exact trusted issuer identifier.
  final String issuer;

  /// Trusted HTTPS authorization endpoint.
  final Uri authorizationEndpoint;

  /// Registered external OIDC client identifier.
  final String clientId;

  /// Fixed, origin-bound callback URI.
  final Uri redirectUri;

  /// Trusted code exchange and signed-token verification adapter.
  final OidcCodeExchange exchange;

  /// Trusted subject-to-tenant and policy mapping.
  final OidcMembershipResolver resolveMembership;

  /// Expiry for a single browser authorization attempt.
  final Duration attemptLifetime;

  /// Maximum number of pending sign-ins.
  final int maxPending;

  final _pending = <String, _OidcAttempt>{};

  static bool _trustedEndpoint(Uri uri) =>
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasFragment;

  /// Starts a trusted redirect using a one-time attempt and S256 PKCE.
  shelf.Response begin(Request request) {
    if (request.method != 'GET') throw _requestForbidden();
    sessions.requireTransport(request);
    final now = sessions._clock();
    _pending.removeWhere(
      (_, attempt) => !attempt.created.add(attemptLifetime).isAfter(now),
    );
    final old = _readCookie(request, sessions._loginCookieName);
    if (old != null) _pending.remove(old);
    if (_pending.length >= maxPending) {
      throw OperationProblem(
        'browser.login_capacity',
        503,
        'Sign-in capacity reached',
      );
    }
    final attempt = _OidcAttempt(_secret(), _secret(), _secret(), now);
    final handle = _secret();
    _pending[handle] = attempt;
    final challenge = base64Url
        .encode(sha256.convert(ascii.encode(attempt.verifier)).bytes)
        .replaceAll('=', '');
    final redirect = authorizationEndpoint.replace(
      queryParameters: {
        'response_type': 'code',
        'scope': 'openid',
        'client_id': clientId,
        'redirect_uri': redirectUri.toString(),
        'state': attempt.state,
        'nonce': attempt.nonce,
        'code_challenge_method': 'S256',
        'code_challenge': challenge,
      },
    );
    return shelf.Response.found(
      redirect,
      headers: {
        HttpHeaders.cacheControlHeader: 'no-store',
        HttpHeaders.setCookieHeader: sessions._cookie(
          sessions._loginCookieName,
          handle,
          attemptLifetime.inSeconds,
        ),
        'referrer-policy': 'no-referrer',
      },
    );
  }

  /// Exchanges a one-time, session-bound code and issues a rotated session.
  Future<shelf.Response> callback(
    Request request, {
    String redirectTo = '/',
  }) async {
    if (request.method != 'GET' ||
        request.uri.origin != redirectUri.origin ||
        request.uri.path != redirectUri.path ||
        !isLocalBrowserPath(redirectTo)) {
      throw _requestForbidden();
    }
    final handle = _readCookie(request, sessions._loginCookieName);
    final attempt = _pending[handle];
    final query = request.uri.queryParametersAll;
    final code = query['code'];
    final state = query['state'];
    final issuerParam = query['iss'];
    final now = sessions._clock();
    if (attempt == null ||
        !attempt.created.add(attemptLifetime).isAfter(now) ||
        code == null ||
        code.length != 1 ||
        code.single.isEmpty ||
        code.single.length > 2048 ||
        state == null ||
        state.length != 1 ||
        !_matchesSecret(attempt.state, state.single) ||
        (issuerParam != null &&
            (issuerParam.length != 1 || issuerParam.single != issuer)) ||
        query.containsKey('error')) {
      throw _authenticationRequired();
    }
    _pending.remove(handle);
    try {
      final token = await exchange(
        code: code.single,
        verifier: attempt.verifier,
        redirectUri: redirectUri,
      );
      final verifiedAt = sessions._clock();
      if (token == null ||
          token.issuer != issuer ||
          token.subject.isEmpty ||
          !token.audience.contains(clientId) ||
          ((token.authorizedParty != null || token.audience.length > 1) &&
              token.authorizedParty != clientId) ||
          !_matchesSecret(attempt.nonce, token.nonce) ||
          !token.expiresAt.isAfter(verifiedAt) ||
          !token.expiresAt.isAfter(token.issuedAt) ||
          token.issuedAt.isAfter(verifiedAt.add(const Duration(seconds: 60))) ||
          token.issuedAt.isBefore(
            attempt.created.subtract(const Duration(seconds: 60)),
          )) {
        throw _authenticationRequired();
      }
      final principal = await resolveMembership(token);
      final completedAt = sessions._clock();
      if (principal == null ||
          principal.issuer != issuer ||
          principal.subject != token.subject ||
          !token.expiresAt.isAfter(completedAt) ||
          !attempt.created.add(attemptLifetime).isAfter(completedAt)) {
        throw _authenticationRequired();
      }
      final session = sessions.rotate(request, principal);
      return shelf.Response.seeOther(
        redirectTo,
        headers: {
          HttpHeaders.cacheControlHeader: 'no-store',
          HttpHeaders.setCookieHeader: [
            sessions.sessionCookie(session),
            sessions._cookie(sessions._loginCookieName, '', 0),
          ],
          'referrer-policy': 'no-referrer',
        },
      );
    } on Object {
      throw _authenticationRequired();
    }
  }
}

final class _OidcAttempt {
  const _OidcAttempt(this.state, this.nonce, this.verifier, this.created);

  final String state;
  final String nonce;
  final String verifier;
  final DateTime created;
}

final _unsafeLocalPath = RegExp(r'[\\\x00-\x20\x7f]');

/// Whether a form action or redirect is a fixed same-origin path.
bool isLocalBrowserPath(String value) {
  if (!value.startsWith('/') ||
      value.startsWith('//') ||
      _unsafeLocalPath.hasMatch(value)) {
    return false;
  }
  final uri = Uri.tryParse(value);
  if (uri == null || uri.hasAuthority || uri.hasScheme || uri.hasFragment) {
    return false;
  }
  try {
    final path = Uri.decodeComponent(uri.path);
    return path.startsWith('/') &&
        !path.startsWith('//') &&
        !_unsafeLocalPath.hasMatch(path);
  } on FormatException {
    return false;
  }
}

/// Registers OIDC login, its bound callback, and a POST-only logout.
final class BrowserIdentityRoutes {
  /// Defines the fixed local paths for one external provider.
  BrowserIdentityRoutes({
    required this.signIn,
    this.loginPath = '/login',
    this.logoutPath = '/logout',
    this.signedInPath = '/',
    this.signedOutPath = '/',
  }) {
    final routes = [loginPath, logoutPath, signIn.redirectUri.path];
    if (routes.toSet().length != routes.length ||
        routes.any((path) => !_route.hasMatch(path)) ||
        !isLocalBrowserPath(signedInPath) ||
        !isLocalBrowserPath(signedOutPath)) {
      throw ArgumentError('Invalid browser identity routes');
    }
  }

  /// Configured external OIDC browser sign-in.
  final OidcBrowserSignIn signIn;

  /// GET route that begins a new login attempt.
  final String loginPath;

  /// POST route that revokes the authenticated session.
  final String logoutPath;

  /// Fixed destination after a successful login.
  final String signedInPath;

  /// Fixed destination after successful logout.
  final String signedOutPath;

  static final _route = RegExp(r'^(?:/[A-Za-z0-9_~-]+)+$');
  static final _plainFormToken = RegExp(r'^__csrf=([A-Za-z0-9_-]{43})$');

  /// Adds the identity handlers without overriding existing routes.
  void register(Router router) {
    final callbackPath = signIn.redirectUri.path;
    final paths = [
      ('GET', loginPath),
      ('GET', callbackPath),
      ('POST', logoutPath),
    ];
    if (router.routes.any(
      (route) => paths.any(
        ((String, String) entry) => route.matches(entry.$1, entry.$2),
      ),
    )) {
      throw ArgumentError(
        'Browser identity route conflicts with an existing route',
      );
    }
    router
      ..get(loginPath, (request, _) => _safe(() => signIn.begin(request)))
      ..get(
        callbackPath,
        (request, _) =>
            _safe(() => signIn.callback(request, redirectTo: signedInPath)),
      )
      ..post(logoutPath, (request, _) => _safe(() => _logout(request)));
  }

  Future<shelf.Response> _logout(Request request) async {
    final sessions = signIn.sessions..requireOrigin(request);
    String? formToken;
    if (!request.headers.containsKey('x-csrf-token')) {
      final type = request.contentType?.split(';').first.trim().toLowerCase();
      if (type != 'application/x-www-form-urlencoded') {
        throw _requestForbidden();
      }
      try {
        final body = await readOperationBody(request, 128);
        final match = _plainFormToken.firstMatch(body);
        if (match == null || match.end != body.length) {
          throw _requestForbidden();
        }
        formToken = match[1];
      } on FormatException {
        throw _requestForbidden();
      }
    }
    final clear = sessions.logout(request, formToken: formToken);
    return shelf.Response.seeOther(
      signedOutPath,
      headers: {
        HttpHeaders.cacheControlHeader: 'no-store',
        HttpHeaders.setCookieHeader: clear,
        'referrer-policy': 'no-referrer',
      },
    );
  }

  static Future<shelf.Response> _safe(
    FutureOr<shelf.Response> Function() build,
  ) async {
    final correlationId = newOperationCorrelationId();
    try {
      return await build();
    } on OperationProblem catch (problem) {
      return operationProblemResponse(problem, correlationId);
    } on Object {
      return operationProblemResponse(
        OperationProblem('operation.failed', 500, 'Operation failed'),
        correlationId,
      );
    }
  }
}
