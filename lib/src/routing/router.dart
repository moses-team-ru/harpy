// Mount patterns are normalized in place, and malformed request arguments
// are converted to HTTP errors at the routing boundary.
// ignore_for_file: parameter_assignments, avoid_catching_errors

import 'package:harpy/harpy.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:talker/talker.dart';

/// Router class for handling HTTP routes
///
/// Provides RESTful routing with parameter support and middleware integration.
class Router {
  final List<Route> _routes = <Route>[];
  final List<shelf.Middleware> _middlewares = <shelf.Middleware>[];
  final _mountedMiddleware = <Route, List<shelf.Middleware>>{};
  final _routeHandlers = <Route, shelf.Handler>{};

  /// Talker instance for logging
  final Talker _talker = Talker();

  /// Add middleware to the router
  void use(shelf.Middleware middleware) {
    _middlewares.add(middleware);
    _routeHandlers.clear();
  }

  /// Add a GET route
  void get(String pattern, Handler handler) =>
      _addRoute('GET', pattern, handler);

  /// Add a POST route
  void post(String pattern, Handler handler) =>
      _addRoute('POST', pattern, handler);

  /// Add a PUT route
  void put(String pattern, Handler handler) =>
      _addRoute('PUT', pattern, handler);

  /// Add a DELETE route
  void delete(String pattern, Handler handler) =>
      _addRoute('DELETE', pattern, handler);

  /// Add a PATCH route
  void patch(String pattern, Handler handler) =>
      _addRoute('PATCH', pattern, handler);

  /// Add a HEAD route
  void head(String pattern, Handler handler) =>
      _addRoute('HEAD', pattern, handler);

  /// Add a OPTIONS route
  void options(String pattern, Handler handler) =>
      _addRoute('OPTIONS', pattern, handler);

  /// Add a route for any HTTP method
  void any(String pattern, Handler handler) {
    const List<String> methods = <String>[
      'GET',
      'POST',
      'PUT',
      'DELETE',
      'PATCH',
      'HEAD',
      'OPTIONS',
    ];
    for (final String method in methods) {
      _addRoute(method, pattern, handler);
    }
  }

  /// Add a route for multiple HTTP methods
  void match(List<String> methods, String pattern, Handler handler) {
    for (final String method in methods) {
      _addRoute(method, pattern, handler);
    }
  }

  /// Add a sub-router with a prefix
  void mount(String prefix, Router subrouter) {
    for (final route in subrouter.routes) {
      final String newPattern = _combinePaths(prefix, route.pattern);
      final mounted =
          Route.fromPattern(route.method, newPattern, route.handler);
      _routes.add(mounted);
      _mountedMiddleware[mounted] = [
        ...subrouter._middlewares,
        ...?subrouter._mountedMiddleware[route],
      ];
    }
  }

  /// Add a route with custom method
  void _addRoute(String method, String pattern, Handler handler) {
    final Route route = Route.fromPattern(method, pattern, handler);
    _routes.add(route);
  }

  /// Convert router to Shelf handler
  shelf.Handler toHandler() => (shelf.Request request) {
        final method = request.method;
        final path = _normalizedPath(request);
        for (final route in _routes) {
          if (route.matches(method, path)) {
            final handler =
                _routeHandlers.putIfAbsent(route, () => _routeHandler(route));
            return handler(request);
          }
        }
        return shelf.Response.notFound('Route not found: $method $path');
      };

  String _normalizedPath(shelf.Request request) {
    final path = request.requestedUri.path;
    return path != '/' && path.endsWith('/')
        ? path.substring(0, path.length - 1)
        : path;
  }

  shelf.Handler _routeHandler(Route route) {
    final middlewares = [..._middlewares, ...?_mountedMiddleware[route]];
    shelf.Handler handler = (request) => _dispatchRoute(route, request);
    for (final middleware in middlewares.reversed) {
      handler = middleware(handler);
    }
    return handler;
  }

  Future<shelf.Response> _dispatchRoute(
      Route route, shelf.Request request) async {
    final params = route.extractParams(_normalizedPath(request));
    final req = Request(request);
    params.forEach(req.addParam);
    final res = Response();

    try {
      final result = await route.handler(req, res);
      if (result is shelf.Response) return result;
      return result == null ? res.empty() : res.json(result);
    } on FormatException catch (error) {
      _talker.error('Format error in route handler: $error');
      return res.badRequest({
        'error': 'Bad Request',
        'message': error.message,
      });
    } on ArgumentError catch (error) {
      _talker.error('Argument error in route handler: $error');
      return res.badRequest({
        'error': 'Bad Request',
        'message': error.message,
      });
    } on Exception catch (error, stackTrace) {
      _talker
        ..error('Error in route handler: $error')
        ..error('Stack trace: $stackTrace');
      return res.internalServerError({
        'error': 'Internal server error',
        'message': 'An unexpected error occurred',
        'type': error.runtimeType.toString(),
      });
    }
  }

  /// Get all registered routes
  List<Route> get routes => List.unmodifiable(_routes);

  /// Get all registered middlewares
  List<shelf.Middleware> get middlewares => List.unmodifiable(_middlewares);

  /// Combine two path segments
  String _combinePaths(String prefix, String suffix) {
    // Remove trailing slash from prefix
    if (prefix.endsWith('/') && prefix.length > 1) {
      prefix = prefix.substring(0, prefix.length - 1);
    }

    // Remove leading slash from suffix
    if (suffix.startsWith('/')) {
      suffix = suffix.substring(1);
    }

    // Handle root path
    if (prefix.isEmpty || prefix == '/') {
      return '/$suffix';
    }

    if (suffix.isEmpty) {
      return prefix;
    }

    return '$prefix/$suffix';
  }

  /// Print all registered routes (for debugging)
  void printRoutes() {
    _talker.info('Registered routes:');
    for (final Route route in _routes) {
      _talker.verbose('  ${route.method.padRight(7)} ${route.pattern}');
    }
  }
}
