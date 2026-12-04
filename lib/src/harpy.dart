import 'dart:async';
import 'dart:io';

import 'package:harpy/src/application/browser_forms.dart';
import 'package:harpy/src/application/browser_identity.dart';
import 'package:harpy/src/application/operation_http.dart';
import 'package:harpy/src/config/configuration.dart';
import 'package:harpy/src/database/database.dart';
import 'package:harpy/src/middleware/auth_middleware.dart';
import 'package:harpy/src/middleware/cors_middleware.dart';
import 'package:harpy/src/middleware/logging_middleware.dart';
import 'package:harpy/src/middleware/middleware.dart';
import 'package:harpy/src/middleware/scheduler_middleware.dart';
import 'package:harpy/src/routing/router.dart';
import 'package:harpy/src/scheduler/task.dart';
import 'package:harpy/src/server/harpy_server.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:talker/talker.dart';

/// Main Harpy application class
///
/// This is the primary entry point for creating Harpy web applications.
/// It provides a fluent API for routing, middleware, and server configuration.
class Harpy {
  /// Create a new Harpy application
  /// [config] Optional configuration object, defaults to environment variables
  Harpy({Configuration? config})
      : _config = config ?? Configuration.fromEnvironment();
  final Router _router = Router();
  final HttpOperationRegistry _operations = HttpOperationRegistry();
  final Talker _talker = Talker();
  final List<shelf.Middleware> _globalMiddlewares = [];
  final Configuration _config;

  HarpyServer? _server;
  Future<void>? _starting;
  Future<void>? _closing;
  Database? _database;
  SchedulerMiddleware? _scheduler;

  /// Add global middleware to the application
  void use(shelf.Middleware middleware) => _globalMiddlewares.add(middleware);

  /// Add CORS middleware with default settings
  void enableCors({
    String? origin,
    List<String>? allowedMethods,
    List<String>? allowedHeaders,
    bool credentials = false,
    int maxAge = 86400,
  }) =>
      use(cors(
        origin: origin,
        allowedMethods: allowedMethods,
        allowedHeaders: allowedHeaders,
        credentials: credentials,
        maxAge: maxAge,
      ));

  /// Add logging middleware
  void enableLogging({
    bool logBody = false,
    bool logHeaders = false,
    Function(String)? logger,
  }) =>
      use(logging(logBody: logBody, logHeaders: logHeaders, logger: logger));

  /// Add authentication middleware
  void enableAuth({
    String? jwtSecret,
    List<String> excludePaths = const [],
    FutureOr<bool> Function(String token)? customValidator,
    FutureOr<bool> Function(String username, String password)? basicValidator,
  }) =>
      use(auth(
        jwtSecret: jwtSecret,
        excludePaths: excludePaths,
        customValidator: customValidator,
        basicValidator: basicValidator,
      ));

  /// Enable scheduler middleware for task scheduling
  ///
  /// This middleware allows you to run background tasks at regular intervals,
  /// at specific times, or immediately on startup.
  ///
  /// Example:
  /// ```dart
  /// app.enableScheduler();
  /// app.addTask(MyPeriodicTask());
  /// ```
  void enableScheduler() {
    _scheduler = SchedulerMiddleware();
    use(_scheduler!.middleware());
  }

  /// Add a task to the scheduler
  ///
  /// The task must extend the [Task] class and implement the execute() method.
  /// Tasks can be periodic, scheduled, or instant.
  ///
  /// Example:
  /// ```dart
  /// app.addTask(Task.periodic(
  ///   id: 'cleanup',
  ///   interval: Duration(hours: 1),
  /// ));
  /// ```
  void addTask(Task task) {
    if (_scheduler == null) {
      throw StateError(
        'Scheduler is not enabled. Call enableScheduler() first.',
      );
    }
    _scheduler!.add(task);
  }

  /// Remove a task from the scheduler by its ID
  ///
  /// Example:
  /// ```dart
  /// app.removeTask('cleanup');
  /// ```
  void removeTask(String id) {
    if (_scheduler == null) {
      _talker.warning('Scheduler is not enabled, cannot remove task: $id');
      return;
    }
    _scheduler!.remove(id);
  }

  /// Stop the scheduler and all running tasks
  ///
  /// This is automatically called when the server is closed.
  void stopScheduler() {
    _scheduler?.stop();
  }

  /// Get the number of active scheduled tasks
  int get taskCount => _scheduler?.taskCount ?? 0;

  /// Get a list of all scheduled task IDs
  List<String> get taskIds => _scheduler?.taskIds ?? [];

  /// Connect to database and enable database middleware
  Future<void> connectToDatabase(Map<String, dynamic> dbConfig) async {
    // Enable database in context for middleware
    _database = await Database.connect(dbConfig);
  }

  /// Get database instance
  Database? get database => _database;

  /// Disconnect from database
  Future<void> disconnectDatabase() async {
    if (_database != null) {
      await _database!.close();
      _database = null;
    }
  }

  /// Registers a declared HTTP operation on this application's router.
  void operation<I, O>(HttpOperationBinding<I, O> binding) =>
      _operations.register(_router, binding);

  /// Registers a declared browser edit form on this application's router.
  void operationForm<I, O>(BrowserOperationForm<I, O> form) =>
      form.register(_router);

  /// Registers a configured OIDC browser sign-in and protected logout.
  void browserIdentity(BrowserIdentityRoutes identity) =>
      identity.register(_router);

  /// Declared HTTP operation bindings available for contract projection.
  List<HttpOperationBinding<Object?, Object?>> get operations =>
      _operations.bindings;

  /// Reports routes that are callable but have no declared JSON contract.
  List<Map<String, Object?>> get undocumentedRoutes =>
      _operations.undocumentedRoutes(_router);

  // Route methods

  /// Add a GET route
  void get(String pattern, Handler handler) => _router.get(pattern, handler);

  /// Add a POST route
  void post(String pattern, Handler handler) => _router.post(pattern, handler);

  /// Add a PUT route
  void put(String pattern, Handler handler) => _router.put(pattern, handler);

  /// Add a DELETE route
  void delete(String pattern, Handler handler) =>
      _router.delete(pattern, handler);

  /// Add a PATCH route
  void patch(String pattern, Handler handler) =>
      _router.patch(pattern, handler);

  /// Add a HEAD route
  void head(String pattern, Handler handler) => _router.head(pattern, handler);

  /// Add a OPTIONS route
  void options(String pattern, Handler handler) =>
      _router.options(pattern, handler);

  /// Add a route for any HTTP method
  void any(String pattern, Handler handler) => _router.any(pattern, handler);

  /// Add a route for multiple HTTP methods
  void match(List<String> methods, String pattern, Handler handler) =>
      _router.match(methods, pattern, handler);

  /// Mount a sub-router with prefix
  void mount(String prefix, Router subrouter) =>
      _router.mount(prefix, subrouter);

  /// Create the Shelf pipeline with all middlewares
  shelf.Handler _createPipeline() {
    shelf.Handler handler = _router.toHandler();

    // Apply global middlewares in reverse order (last added applies first)
    for (final middleware in _globalMiddlewares.reversed) {
      handler = middleware(handler);
    }

    return handler;
  }

  /// Start the HTTP server on a specified or configured port.
  Future<void> listen({
    String? host,
    int? port,
    SecurityContext? securityContext,
    bool shared = false,
  }) async {
    await _startServer(
      host: host,
      port: port,
      securityContext: securityContext,
      shared: shared,
      minimumPort: 1,
    );
  }

  /// Start the HTTP server and return its underlying server.
  ///
  /// Port zero requests an automatically assigned port. Use [close] to stop
  /// the server and release application resources.
  Future<HttpServer> serve({
    String? host,
    int? port,
    SecurityContext? securityContext,
    bool shared = false,
  }) =>
      _startServer(
        host: host,
        port: port,
        securityContext: securityContext,
        shared: shared,
        minimumPort: 0,
      );

  Future<HttpServer> _startServer({
    required String? host,
    required int? port,
    required SecurityContext? securityContext,
    required bool shared,
    required int minimumPort,
  }) async {
    if (_server != null || _closing != null) {
      throw StateError('The server is starting, running, or closing.');
    }

    final serverHost =
        host ?? (_config.get<String>('host') as String?) ?? 'localhost';
    final serverPort = port ?? _getValidPort() ?? 8080;
    if (serverPort < minimumPort || serverPort > 65535) {
      throw ArgumentError(
        'Port must be between $minimumPort and 65535, got: $serverPort',
      );
    }

    final server = HarpyServer(
      host: serverHost,
      port: serverPort,
      securityContext: securityContext,
      shared: shared,
    );
    _server = server;
    final starting =
        Future<void>.microtask(() => server.listen(_createPipeline()));
    _starting = starting;
    try {
      await starting;
      return server.httpServer!;
    } on Object {
      _server = null;
      rethrow;
    } finally {
      _starting = null;
    }
  }

  int? _getValidPort() {
    final portConfig = _config.get<String>('port') as String?;
    if (portConfig == null) return null;

    final port = int.tryParse(portConfig);
    if (port == null) {
      _talker
          .warning('Invalid port configuration "$portConfig", using default');
      return null;
    }
    return port;
  }

  /// Stop the managed server, scheduler, and database connection.
  Future<void> close({bool force = false}) =>
      _closing ??= Future<void>.microtask(() => _close(force: force))
          .whenComplete(() => _closing = null);

  Future<void> _close({required bool force}) async {
    try {
      stopScheduler();
    } finally {
      try {
        final starting = _starting;
        if (starting != null) {
          try {
            await starting;
          } on Object {
            // The start caller receives the bind failure.
          }
        }
        await _server?.close(force: force);
        _server = null;
      } finally {
        await disconnectDatabase();
      }
    }
  }

  /// Get application configuration
  Configuration get config => _config;

  /// Get the router instance
  Router get router => _router;

  /// Check if server is running
  bool get isRunning => _server?.isRunning ?? false;

  /// Print all registered routes (for debugging)
  void printRoutes() => _router.printRoutes();
}
