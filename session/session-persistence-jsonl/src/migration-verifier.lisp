;;;; migration-verifier.lisp --- verification of a staged current generation
;;;;
;;;; Port of packages/session/session-persistence-jsonl/src/migration-verifier.ts.
;;;;
;;;; Upstream runs the whole-generation verification inside a fresh
;;;; `node:worker_threads' worker so a long decode never blocks the event loop,
;;;; and bounds how many verifiers run at once with a small scheduler.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Verification runs synchronously in the calling thread
;;;;     There is no worker thread and no event loop to keep free: this port's
;;;;     whole stack is synchronous (see `log.md' §4.4), so the verification the
;;;;     worker performed is `VERIFY-JSONL-CURRENT-GENERATION' called directly.
;;;;     The observable contract — validate the staged or competing generation and
;;;;     answer its stable identity, byte count, and digest — is unchanged.
;;;;   The concurrency bound and the worker lifecycle are gone
;;;;     `MAX_CONCURRENT_VERIFIERS' and `VerificationScheduler' existed to bound
;;;;     worker memory and to queue waiters; with no worker there is no concurrent
;;;;     verifier to bound and no waiter to grant.  The abort/terminate dance, the
;;;;     response envelope, and the `worker.cjs' bootstrap are gone with them.
;;;;   `signal' is carried, not read
;;;;     The option is accepted for parity and ignored, since this port has no
;;;;     `AbortSignal'; a cancellation cannot interrupt a synchronous call.

(in-package #:eikonal.harness.session.session-persistence-jsonl)

(defun verify-current-generation-in-worker (path compression expected-id expected-event-count
                                            &optional expected-prefix signal)
  "Verify one current generation and answer its stable identity, bytes, and digest.

Upstream spawns a Worker for this; the port verifies in the calling thread and
documents the substitution in the file header.  SIGNAL is accepted and ignored."
  (declare (ignore signal))
  (verify-jsonl-current-generation path compression expected-id expected-event-count expected-prefix))
