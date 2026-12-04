import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:harpy/src/runs/frozen_run_plan.dart';

/// Exact trusted image and toolchain identities for a registered worker.
typedef RunnerArtifactPins = ({String imageDigest, String toolchainDigest});

/// Controls that an independent attestor must verify before admission.
enum RunnerIsolationControl {
  /// A disposable Linux guest or dedicated disposable Linux worker exists.
  disposableLinux,

  /// Distinct execution contexts isolate the candidate and verifier.
  separateCandidateAndVerifier,

  /// Both environments are reserved exclusively for the challenged attempt.
  exclusiveAttemptEnvironments,

  /// Writable paths are limited to the candidate's workspace and scratch.
  confinedWrites,

  /// Frozen checks and fixtures are outside candidate write access.
  protectedChecks,

  /// Host files, credentials, privileged sockets and unrelated processes are hidden.
  noAmbientAccess,

  /// A default-deny policy enforces the configured egress restrictions.
  restrictedNetwork,

  /// The configured process, memory and time bounds are enforced.
  resourceLimits,
}

/// Source classified by the trusted deployment verifier.
enum RunnerProofOrigin {
  /// Attestation authenticated by the independent deployment control plane.
  deploymentAttestation,

  /// Output from a provider or candidate without independent attestation.
  selfReported,
}

/// Stable local reasons for withholding verified admission.
enum RunnerQualificationFailure {
  /// The selected worker does not have trusted artifact pins.
  unregisteredWorker,

  /// An authenticated deployment verifier did not supply usable proof.
  proofUnavailable,

  /// The evidence comes from a provider or candidate's own report.
  untrustedSource,

  /// The proof differs from the challenge, pinned artifacts, or policy.
  bindingMismatch,

  /// The proof does not fall within the challenge's time window.
  staleProof,

  /// The measured environments or isolation controls are insufficient.
  incompleteIsolation,
}

/// Unique challenge sent only through the deployment verifier.
final class RunnerQualificationChallenge {
  RunnerQualificationChallenge._({
    required this.worker,
    required this.run,
    required this.planDigest,
    required this.policyDigest,
    required this.artifacts,
    required this.issuedAt,
    required this.deadline,
  }) : nonce = base64UrlEncode(List.generate(32, (_) => _random.nextInt(256)));

  static final _random = Random.secure();

  /// Trusted worker registration key.
  final String worker;

  /// Durable attempt identity from the controller.
  final String run;

  /// Digest of the frozen acceptance plan.
  final String planDigest;

  /// Digest of the deployment-controlled network and resource policy.
  final String policyDigest;

  /// Allowlisted artifact pair the worker must prove it is actually using.
  final RunnerArtifactPins artifacts;

  /// Time when the controller generated the challenge.
  final DateTime issuedAt;

  /// Latest time at which this challenge can yield a receipt.
  final DateTime deadline;

  /// Unpredictable per-request nonce.
  final String nonce;

  /// Canonical complete challenge binding for attestation.
  String get digest => digestRunBytes(
    utf8.encode(
      jsonEncode({
        'contract': 'harpy-runner-qualification-v1',
        'nonce': nonce,
        'worker': worker,
        'run': run,
        'plan': planDigest,
        'policy': policyDigest,
        'image': artifacts.imageDigest,
        'toolchain': artifacts.toolchainDigest,
        'issuedAt': issuedAt.microsecondsSinceEpoch,
        'deadline': deadline.microsecondsSinceEpoch,
      }),
    ),
  );
}

/// Claims extracted from an independently authenticated attestation.
///
/// The trusted verifier must validate the evidence signature and provenance,
/// then return the actual signed claims and measurements. It must not populate
/// expected fields from the requested challenge in place of measurements.
final class RunnerIsolationProof {
  /// Constructs verified attestation claims from the deployment adapter.
  RunnerIsolationProof({
    required this.origin,
    required this.challengeDigest,
    required this.worker,
    required this.artifacts,
    required this.effectivePlanDigest,
    required this.effectivePolicyDigest,
    required this.attestationDigest,
    required this.candidateEnvironment,
    required this.verifierEnvironment,
    required this.observedAt,
    required this.expiresAt,
    required Set<RunnerIsolationControl> controls,
  }) : controls = Set.unmodifiable(controls);

  /// Identifies the authenticated source of the proof.
  final RunnerProofOrigin origin;

  /// Challenge digest carried by the authenticated evidence.
  final String challengeDigest;

  /// Worker identity authenticated by the attestor.
  final String worker;

  /// Artifact identities measured by the attestor.
  final RunnerArtifactPins artifacts;

  /// Digest of the frozen contract installed for the independent verifier.
  final String effectivePlanDigest;

  /// Digest of the actual installed egress and resource policy.
  final String effectivePolicyDigest;

  /// Content digest of the verified attestation, without raw proof data.
  final String attestationDigest;

  /// Opaque attested identity of the candidate environment.
  final String candidateEnvironment;

  /// Opaque attested identity of the independent verifier environment.
  final String verifierEnvironment;

  /// Time when the attestor observed and committed these measurements.
  final DateTime observedAt;

  /// Latest time at which this proof may be used.
  final DateTime expiresAt;

  /// Isolation properties actually confirmed by the attestor.
  final Set<RunnerIsolationControl> controls;
}

/// A short-lived admission receipt for the exact attested environment pair.
///
/// The controller must still atomically claim the attempt in the run store and
/// check the receipt deadline before using these exact environments.
final class RunnerQualificationReceipt {
  const RunnerQualificationReceipt._(
    this.challenge,
    this.proofDigest,
    this.candidateEnvironment,
    this.verifierEnvironment,
    this.expiresAt,
  );

  /// Run, policy and registration bound to the qualification.
  final RunnerQualificationChallenge challenge;

  /// Digest of the independent attestation.
  final String proofDigest;

  /// Exact environment allowed to host the candidate.
  final String candidateEnvironment;

  /// Exact environment allowed to host the verifier.
  final String verifierEnvironment;

  /// Latest time at which the controller may admit this prepared attempt.
  final DateTime expiresAt;
}

/// Fail-closed decision returned by runner admission.
final class RunnerQualificationDecision {
  const RunnerQualificationDecision._(this.receipt, this.failure);

  /// Accepted attestation details, when independent checks succeeded.
  final RunnerQualificationReceipt? receipt;

  /// Reason to record with an isolation-unavailable preparation outcome.
  final RunnerQualificationFailure? failure;
}

/// Checks a trusted deployment attestation without launching or provisioning.
final class RunnerQualifier {
  /// Creates an admission gate with immutable registration and trust policy.
  ///
  /// [verifyProof] must be deployment-owned. It may contact an authenticated
  /// independent verifier, but must never use agent or candidate output as proof.
  RunnerQualifier({
    required Map<String, RunnerArtifactPins> registeredWorkers,
    required FutureOr<RunnerIsolationProof?> Function(
      RunnerQualificationChallenge challenge,
    )
    verifyProof,
    this.challengeLifetime = const Duration(seconds: 15),
    DateTime Function()? clock,
  }) : _registeredWorkers = Map.unmodifiable(registeredWorkers),
       _verifyProof = verifyProof,
       _clock = clock ?? DateTime.now {
    if (challengeLifetime <= Duration.zero ||
        challengeLifetime > const Duration(minutes: 1) ||
        _registeredWorkers.entries.any(
          (entry) =>
              !isRunIdentifier(entry.key) ||
              !isRunDigest(entry.value.imageDigest) ||
              !isRunDigest(entry.value.toolchainDigest),
        )) {
      throw ArgumentError(
        'Invalid trusted runner registration or challenge lifetime.',
      );
    }
  }

  /// Maximum time a challenge remains usable or may await a verifier.
  final Duration challengeLifetime;

  final Map<String, RunnerArtifactPins> _registeredWorkers;
  final FutureOr<RunnerIsolationProof?> Function(RunnerQualificationChallenge)
  _verifyProof;
  final DateTime Function() _clock;

  static final _attemptIdentity = RegExp(r'^[a-f0-9]{32}$');

  /// Verifies a fresh proof for an exact queued attempt and frozen run plan.
  Future<RunnerQualificationDecision> qualify({
    required String worker,
    required String run,
    required FrozenRunPlan plan,
    required String policyDigest,
  }) async {
    final artifacts = _registeredWorkers[worker];
    if (artifacts == null) {
      return const RunnerQualificationDecision._(
        null,
        RunnerQualificationFailure.unregisteredWorker,
      );
    }
    if (!_attemptIdentity.hasMatch(run) || !isRunDigest(policyDigest)) {
      return const RunnerQualificationDecision._(
        null,
        RunnerQualificationFailure.bindingMismatch,
      );
    }
    final issuedAt = _clock();
    final challenge = RunnerQualificationChallenge._(
      worker: worker,
      run: run,
      planDigest: plan.digest,
      policyDigest: policyDigest,
      artifacts: artifacts,
      issuedAt: issuedAt,
      deadline: issuedAt.add(challengeLifetime),
    );
    RunnerIsolationProof? proof;
    try {
      proof = await Future.sync(
        () => _verifyProof(challenge),
      ).timeout(challengeLifetime);
    } on Object {
      return const RunnerQualificationDecision._(
        null,
        RunnerQualificationFailure.proofUnavailable,
      );
    }
    if (proof == null || !isRunDigest(proof.attestationDigest)) {
      return const RunnerQualificationDecision._(
        null,
        RunnerQualificationFailure.proofUnavailable,
      );
    }
    if (proof.origin != RunnerProofOrigin.deploymentAttestation) {
      return const RunnerQualificationDecision._(
        null,
        RunnerQualificationFailure.untrustedSource,
      );
    }
    if (proof.challengeDigest != challenge.digest ||
        proof.worker != worker ||
        proof.artifacts != artifacts ||
        proof.effectivePlanDigest != plan.digest ||
        proof.effectivePolicyDigest != policyDigest) {
      return const RunnerQualificationDecision._(
        null,
        RunnerQualificationFailure.bindingMismatch,
      );
    }

    final now = _clock();
    if (proof.observedAt.isBefore(issuedAt) ||
        proof.observedAt.isAfter(now) ||
        !challenge.deadline.isAfter(now) ||
        !proof.expiresAt.isAfter(now)) {
      return const RunnerQualificationDecision._(
        null,
        RunnerQualificationFailure.staleProof,
      );
    }
    if (!isRunDigest(proof.candidateEnvironment) ||
        !isRunDigest(proof.verifierEnvironment) ||
        proof.candidateEnvironment == proof.verifierEnvironment ||
        !proof.controls.containsAll(RunnerIsolationControl.values)) {
      return const RunnerQualificationDecision._(
        null,
        RunnerQualificationFailure.incompleteIsolation,
      );
    }
    final expiry = proof.expiresAt.isBefore(challenge.deadline)
        ? proof.expiresAt
        : challenge.deadline;
    return RunnerQualificationDecision._(
      RunnerQualificationReceipt._(
        challenge,
        proof.attestationDigest,
        proof.candidateEnvironment,
        proof.verifierEnvironment,
        expiry,
      ),
      null,
    );
  }
}
