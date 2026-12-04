import 'dart:async';

import 'package:harpy/src/runs/frozen_run_plan.dart';
import 'package:harpy/src/runs/runner_qualification.dart';
import 'package:test/test.dart';

void main() {
  String hash(String digit) => ''.padLeft(64, digit);
  final run = ''.padLeft(32, 'a');
  final policy = hash('b');
  final pins = (imageDigest: hash('c'), toolchainDigest: hash('d'));
  final plan = FrozenRunPlan.fromResolved({
    'version': 1,
    'revision': ''.padLeft(40, 'e'),
    'documents': {'manifest.json': hash('a')},
    'checks': {
      'fixture': ['fixture-check'],
    },
    'acceptance': [
      {
        'checks': ['fixture'],
      },
    ],
  });
  late DateTime now;

  setUp(() => now = DateTime.utc(2026));

  RunnerQualifier qualifier(
    FutureOr<RunnerIsolationProof?> Function(RunnerQualificationChallenge)
    verifier,
  ) => RunnerQualifier(
    registeredWorkers: {'worker': pins},
    verifyProof: verifier,
    clock: () => now,
  );

  RunnerIsolationProof proof(
    RunnerQualificationChallenge challenge, {
    RunnerProofOrigin origin = RunnerProofOrigin.deploymentAttestation,
    RunnerArtifactPins? artifacts,
    String? effectivePlan,
    String? effectivePolicy,
    String? verifierEnvironment,
    Set<RunnerIsolationControl>? controls,
    DateTime? observedAt,
  }) => RunnerIsolationProof(
    origin: origin,
    challengeDigest: challenge.digest,
    worker: 'worker',
    artifacts: artifacts ?? pins,
    effectivePlanDigest: effectivePlan ?? challenge.planDigest,
    effectivePolicyDigest: effectivePolicy ?? policy,
    attestationDigest: hash('1'),
    candidateEnvironment: hash('2'),
    verifierEnvironment: verifierEnvironment ?? hash('3'),
    observedAt: observedAt ?? now,
    expiresAt: now.add(const Duration(hours: 1)),
    controls: controls ?? RunnerIsolationControl.values.toSet(),
  );

  Future<RunnerQualificationDecision> qualify(
    RunnerQualifier admission, {
    String worker = 'worker',
    String? attempt,
  }) => admission.qualify(
    worker: worker,
    run: attempt ?? run,
    plan: plan,
    policyDigest: policy,
  );

  test(
    'admits only the independently attested pair within the challenge window',
    () async {
      final gate = qualifier(proof);
      final decision = await qualify(gate);
      expect(decision.failure, isNull);
      final verified = decision.receipt!;
      expect(verified.challenge.run, run);
      expect(verified.challenge.planDigest, plan.digest);
      expect(verified.challenge.artifacts, pins);
      expect(verified.proofDigest, hash('1'));
      expect(verified.candidateEnvironment, hash('2'));
      expect(verified.verifierEnvironment, hash('3'));
      expect(verified.expiresAt, verified.challenge.deadline);
    },
  );

  test(
    'rejects a provider-only report and never calls an unregistered worker',
    () async {
      var calls = 0;
      final gate = qualifier((challenge) {
        calls++;
        return proof(challenge, origin: RunnerProofOrigin.selfReported);
      });
      final unknown = await qualify(gate, worker: 'unregistered');
      expect(unknown.failure, RunnerQualificationFailure.unregisteredWorker);
      expect(calls, 0);
      final provider = await qualify(gate);
      expect(provider.failure, RunnerQualificationFailure.untrustedSource);
      expect(calls, 1);
    },
  );

  test(
    'rejects different image, toolchain, egress policy, or incomplete controls',
    () async {
      Future<void> rejected(
        RunnerIsolationProof Function(RunnerQualificationChallenge) verify,
        RunnerQualificationFailure failure,
      ) async {
        final decision = await qualify(qualifier(verify));
        expect(decision.receipt, isNull);
        expect(decision.failure, failure);
      }

      await rejected(
        (challenge) => proof(
          challenge,
          artifacts: (
            imageDigest: hash('4'),
            toolchainDigest: pins.toolchainDigest,
          ),
        ),
        RunnerQualificationFailure.bindingMismatch,
      );
      await rejected(
        (challenge) => proof(
          challenge,
          artifacts: (
            imageDigest: pins.imageDigest,
            toolchainDigest: hash('4'),
          ),
        ),
        RunnerQualificationFailure.bindingMismatch,
      );
      await rejected(
        (challenge) => proof(challenge, effectivePolicy: hash('5')),
        RunnerQualificationFailure.bindingMismatch,
      );
      await rejected(
        (challenge) => proof(challenge, effectivePlan: hash('5')),
        RunnerQualificationFailure.bindingMismatch,
      );
      await rejected(
        (challenge) => proof(
          challenge,
          controls: {
            ...RunnerIsolationControl.values.where(
              (control) => control != RunnerIsolationControl.protectedChecks,
            ),
          },
        ),
        RunnerQualificationFailure.incompleteIsolation,
      );
      await rejected(
        (challenge) => proof(challenge, verifierEnvironment: hash('2')),
        RunnerQualificationFailure.incompleteIsolation,
      );
    },
  );

  test(
    'rejects stale or replayed proof for the same run or another attempt',
    () async {
      RunnerIsolationProof? first;
      final gate = qualifier((challenge) => first ??= proof(challenge));
      expect((await qualify(gate)).receipt, isNotNull);
      expect(
        (await qualify(gate)).failure,
        RunnerQualificationFailure.bindingMismatch,
      );
      final other = await qualify(gate, attempt: ''.padLeft(32, 'b'));
      expect(other.failure, RunnerQualificationFailure.bindingMismatch);

      final old = qualifier(
        (challenge) => proof(
          challenge,
          observedAt: now.subtract(const Duration(milliseconds: 1)),
        ),
      );
      expect(
        (await qualify(old)).failure,
        RunnerQualificationFailure.staleProof,
      );
    },
  );

  test(
    'redacts verifier failure and rejects after the challenge deadline',
    () async {
      final unavailable = qualifier((_) => throw StateError('private failure'));
      expect(
        (await qualify(unavailable)).failure,
        RunnerQualificationFailure.proofUnavailable,
      );
      final late = qualifier((challenge) {
        now = challenge.deadline;
        return proof(challenge);
      });
      expect(
        (await qualify(late)).failure,
        RunnerQualificationFailure.staleProof,
      );
    },
  );
}
