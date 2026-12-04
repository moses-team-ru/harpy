part of 'durable_work.dart';

/// An approval from a trusted store. Applications should never construct it
/// directly from an unverified request.
final class ApprovedActionGrant {
  /// Binds an exact operation and canonical input to one verified identity.
  const ApprovedActionGrant({
    required this.id,
    required this.issuer,
    required this.subject,
    required this.tenantId,
    required this.action,
    required this.version,
    required this.inputDigest,
    required this.expiresAt,
  });

  /// Stable approval identifier.
  final String id;

  /// Identity provider namespace for the approved caller.
  final String issuer;

  /// The approved caller's stable subject.
  final String subject;

  /// The approved tenant.
  final String tenantId;

  /// The specific action name.
  final String action;

  /// Version of the action contract presented for review.
  final int version;

  /// Canonical digest of the approved input.
  final String inputDigest;

  /// The final instant until which this grant is valid.
  final DateTime expiresAt;

  /// Canonical digest for presenting an action's exact input for approval.
  static String digest(Map<String, Object?> input) =>
      workJsonDigest(encodeDurableData(input));
}

/// An application-owned action policy and its registered durable job.
final class ApprovedActionDefinition {
  /// Creates an approved action for the queue definition.
  const ApprovedActionDefinition({required this.job, required this.authorize});

  /// The job definition validates the action input and sets its effect policy.
  final DurableJobDefinition job;

  /// Checks the current verified principal and detached action inputs.
  final FutureOr<bool> Function(
    VerifiedPrincipal principal,
    Map<String, Object?> input,
  )
  authorize;

  /// Register this version with the queue before starting the executor.
  DurableJobDefinition get queueDefinition => DurableJobDefinition(
    operation: job.operation,
    version: job.version,
    effect: job.effect,
    requiresApproval: true,
    maxAttempts: job.maxAttempts,
    retryDelay: job.retryDelay,
    maxRetryDelay: job.maxRetryDelay,
    validate: (payload) =>
        payload['issuer'] is String &&
        payload['subject'] is String &&
        payload['approvalId'] is String &&
        switch (payload['input']) {
          final Map<String, Object?> input => job.validate(input),
          _ => false,
        },
  );
}

/// Checks live permission and approval before reserving or executing a durable
/// sensitive action.
final class ApprovedActionExecutor {
  /// Configures trusted approval and identity lookups.
  ///
  /// [findApproval] must return only current, authenticated approval records.
  /// [verifyCaller] retrieves current permissions just before a worker acts.
  ApprovedActionExecutor({
    required DurableWorkQueue queue,
    required Iterable<ApprovedActionDefinition> actions,
    required FutureOr<ApprovedActionGrant?> Function(String approvalId)
    findApproval,
    required FutureOr<VerifiedPrincipal?> Function(
      String issuer,
      String subject,
      String tenantId,
    )
    verifyCaller,
  }) : _queue = queue,
       _findApproval = findApproval,
       _verifyCaller = verifyCaller {
    for (final action in actions) {
      final operation = action.job.operation;
      final version = action.job.version;
      final registered = queue._definitions[(operation, version)];
      if (registered == null ||
          !registered.requiresApproval ||
          registered.effect != action.job.effect ||
          _versions.containsKey((operation, version))) {
        throw ArgumentError('Register each approved action version once.');
      }
      _versions[(operation, version)] = action;
      final prior = _latest[operation];
      if (prior == null || prior.job.version < version) {
        _latest[operation] = action;
      }
    }
  }

  final DurableWorkQueue _queue;
  final FutureOr<ApprovedActionGrant?> Function(String) _findApproval;
  final FutureOr<VerifiedPrincipal?> Function(String, String, String)
  _verifyCaller;
  final _latest = <String, ApprovedActionDefinition>{};
  final _versions = <(String, int), ApprovedActionDefinition>{};

  /// Reserves an approved action or returns its previously recorded outcome.
  ///
  /// A repeated submit checks live access and the original input binding.
  /// A recovery after expiry requires a new approval for any pending effect.
  /// [isCancelled] checks transport cancellation just before a new reservation.
  Future<DurableJobSnapshot> submit({
    required VerifiedPrincipal principal,
    required String action,
    required Map<String, Object?> input,
    required String approvalId,
    required String idempotencyKey,
    bool Function()? isCancelled,
  }) async {
    if (!isWorkIdentifier(approvalId) || !isWorkIdentifier(idempotencyKey)) {
      throw const DurableWorkException(DurableWorkErrorCode.invalidPayload);
    }
    final safeInput = decodeWorkJson(encodeDurableData(input));
    final spec = _latest[action];
    if (spec == null) _denied();
    final scope = _scope(principal);
    final digest = ApprovedActionGrant.digest(safeInput);
    final previous = _queue._withDatabase(
      (db) => _queue._dedupedRow(
        db,
        principal.tenantId,
        action,
        scope,
        idempotencyKey,
      ),
    );
    final authorizedSpec = previous == null
        ? spec
        : _versions[(action, previous['version']! as int)];
    if (authorizedSpec == null) _denied();
    await _authorizeSubmission(authorizedSpec, principal, safeInput);
    if (previous != null) {
      if (previous['digest'] != digest) {
        throw const DurableWorkException(
          DurableWorkErrorCode.idempotencyConflict,
        );
      }
      return readWorkSnapshot(previous);
    }
    final grant = await _requireGrant(
      principal,
      authorizedSpec,
      approvalId,
      digest,
    );
    return _queue._transaction((db) {
      _requireFresh(grant);
      final previous = _queue._findDeduped(
        db,
        principal.tenantId,
        action,
        scope,
        idempotencyKey,
        digest,
      );
      if (previous != null) {
        // A concurrent submit may have selected a different version during
        // deployment. Its version must pass its own authorization first.
        if (previous.version != authorizedSpec.job.version) _denied();
        return previous;
      }
      if (isCancelled?.call() ?? false) {
        throw const DurableWorkException(
          DurableWorkErrorCode.submissionCancelled,
        );
      }
      final saved = _queue._enqueue(
        db,
        tenantId: principal.tenantId,
        operation: action,
        version: authorizedSpec.job.version,
        payload: {
          'issuer': principal.issuer,
          'subject': principal.subject,
          'approvalId': grant.id,
          'input': safeInput,
        },
        scope: scope,
        key: idempotencyKey,
        availableAt: null,
        secretReferences: const {},
        identity: digest,
      );
      _bindGrant(db, grant.id, saved.id);
      _queue._audit(
        db,
        saved.id,
        _queue._now,
        'approvedSubmission',
        decision: DurableRecoveryDecision(actor: scope, reason: grant.id),
      );
      return saved;
    });
  }

  /// Claims work from the approved-action pool only.
  DurableJobLease? claim({String? action, String? tenantId}) =>
      _queue._claim(operation: action, tenantId: tenantId, approved: true);

  /// Rechecks live authority and atomically applies a local action.
  Future<DurableJobSnapshot> completeLocal(
    DurableJobLease lease,
    Map<String, Object?>? Function(
      Map<String, Object?> input,
      DurableWorkTransaction transaction,
    )
    apply,
  ) async {
    final checked = await _checkExecution(lease);
    return _queue._completeLocal(lease, (transaction) {
      _requireFresh(checked.grant);
      return apply(checked.input, transaction);
    }, approved: true);
  }

  /// Rechecks live authority and persists dispatch before a remote action.
  ///
  /// The returned key must be passed downstream for idempotent remote actions.
  Future<String> beginRemote(DurableJobLease lease) async {
    final checked = await _checkExecution(lease);
    return _queue._beginRemote(
      lease,
      approved: true,
      authorizeDispatch: () => _requireFresh(checked.grant),
    );
  }

  /// Replaces a previously denied approval with a fresh one for the same job.
  ///
  /// A job with an uncertain remote outcome must first be reconciled by its
  /// operator. The original input, identity, and idempotency key stay bound.
  Future<DurableJobSnapshot> renewApproval({
    required VerifiedPrincipal principal,
    required String jobId,
    required String approvalId,
  }) async {
    checkWorkIdentifier(approvalId);
    final scope = _scope(principal);
    Row? boundRow(Database db) => db
        .select(
          '''
      SELECT * FROM _harpy_jobs WHERE tenant_id = ? AND id = ? AND scope = ?
        AND state = 'quarantined' AND reason = 'authorityDenied'
      ''',
          [principal.tenantId, jobId, scope],
        )
        .firstOrNull;
    final prior = _queue._withDatabase(boundRow);
    if (prior == null) _denied();
    final spec =
        _versions[(prior['operation']! as String, prior['version']! as int)];
    if (spec == null) _denied();
    final payload = decodeWorkJson(prior['payload']! as String);
    final input = payload['input']! as Map<String, Object?>;
    await _authorizeSubmission(spec, principal, input);
    final grant = await _requireGrant(
      principal,
      spec,
      approvalId,
      ApprovedActionGrant.digest(input),
    );
    return _queue._transaction((db) {
      _requireFresh(grant);
      final row = boundRow(db);
      if (row == null || row['generation'] != prior['generation']) _denied();
      final now = _queue._now;
      _bindGrant(db, grant.id, jobId);
      db.execute('UPDATE _harpy_jobs SET payload = ? WHERE id = ?', [
        encodeDurableData({...payload, 'approvalId': grant.id}),
        jobId,
      ]);
      _queue
        .._reset(db, jobId, now)
        .._audit(
          db,
          jobId,
          now,
          'renewedApproval',
          decision: DurableRecoveryDecision(actor: scope, reason: grant.id),
        );
      return readWorkSnapshot(_queue._byId(db, jobId));
    });
  }

  Future<({ApprovedActionGrant grant, Map<String, Object?> input})>
  _checkExecution(DurableJobLease lease) async {
    _queue._checkAuthority(lease, true);
    try {
      final spec = _versions[(lease.job.operation, lease.job.version)];
      if (spec == null) _denied();
      final issuer = lease.payload['issuer']! as String;
      final subject = lease.payload['subject']! as String;
      final input = lease.payload['input']! as Map<String, Object?>;
      final principal = await _verifyCaller(
        issuer,
        subject,
        lease.job.tenantId,
      );
      if (principal == null ||
          principal.issuer != issuer ||
          principal.subject != subject ||
          principal.tenantId != lease.job.tenantId ||
          !await spec.authorize(principal, input)) {
        _denied();
      }
      final grant = await _requireGrant(
        principal,
        spec,
        lease.payload['approvalId']! as String,
        ApprovedActionGrant.digest(input),
      );
      return (grant: grant, input: input);
    } on DurableWorkException catch (error) {
      if (error.code == DurableWorkErrorCode.authorityDenied) {
        _queue._transaction((db) {
          final now = _queue._now;
          final row = _queue._requireLease(db, lease, now);
          if (row['dispatch_started'] == 0) {
            _queue._transition(
              db,
              lease.job.id,
              DurableJobState.quarantined,
              now,
              reason: 'authorityDenied',
            );
          }
        });
      }
      rethrow;
    }
  }

  Future<void> _authorizeSubmission(
    ApprovedActionDefinition spec,
    VerifiedPrincipal principal,
    Map<String, Object?> input,
  ) async {
    if (!await spec.authorize(principal, input)) _denied();
    final current = await _verifyCaller(
      principal.issuer,
      principal.subject,
      principal.tenantId,
    );
    if (current == null ||
        current.issuer != principal.issuer ||
        current.subject != principal.subject ||
        current.tenantId != principal.tenantId ||
        !await spec.authorize(current, input)) {
      _denied();
    }
  }

  Future<ApprovedActionGrant> _requireGrant(
    VerifiedPrincipal principal,
    ApprovedActionDefinition spec,
    String approvalId,
    String digest,
  ) async {
    final grant = await _findApproval(approvalId);
    if (grant == null ||
        grant.id != approvalId ||
        grant.issuer != principal.issuer ||
        grant.subject != principal.subject ||
        grant.tenantId != principal.tenantId ||
        grant.action != spec.job.operation ||
        grant.version != spec.job.version ||
        grant.inputDigest != digest) {
      _denied();
    }
    _requireFresh(grant);
    return grant;
  }

  void _bindGrant(Database db, String grantId, String jobId) {
    db.execute(
      '''
      INSERT INTO _harpy_action_grants (approval_id, job_id) VALUES (?, ?)
      ON CONFLICT(approval_id) DO NOTHING
      ''',
      [grantId, jobId],
    );
    final bound = db.select(
      'SELECT job_id FROM _harpy_action_grants WHERE approval_id = ?',
      [grantId],
    ).single;
    if (bound['job_id'] != jobId) _denied();
  }

  void _requireFresh(ApprovedActionGrant grant) {
    if (grant.expiresAt.millisecondsSinceEpoch <= _queue._now) _denied();
  }

  static String _scope(VerifiedPrincipal principal) =>
      'approval:${workJsonDigest(encodeWorkJson({'issuer': principal.issuer, 'subject': principal.subject}))}';

  static Never _denied() =>
      throw const DurableWorkException(DurableWorkErrorCode.authorityDenied);
}
