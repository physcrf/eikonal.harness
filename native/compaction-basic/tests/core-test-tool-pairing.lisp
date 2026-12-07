;;;; tool-pairing.lisp --- the balance fold over a surface
;;;;
;;;; Port of `compaction/tests/tool-pairing.spec.ts'.  The classifications, the
;;;; surface-identity rebuild, and the corrupt-surface refusals are ported one for
;;;; one; the adaptations are stated once here rather than repeated:
;;;;
;;;;   * the original's cache-refresh case counts `session.eventAt' reads through
;;;;     a duck-typed session object, and two more cases build a session whose
;;;;     surface the log does not back (`{ eventAt, surface }').  A Common Lisp
;;;;     session is not duck-typed, and the public API refuses to build a log
;;;;     whose surface and events disagree, so those cases keep their observable
;;;;     part and drop the read counting: an unchanged surface answers the same, a
;;;;     log-only append changes nothing, an appended node is folded, and a
;;;;     replacement rebuilds.  The dropped cases are named in the case that
;;;;     replaces them.
;;;;   * `surfaceSeq' is SUITE.LISP's SURFACE-SEQ, and a stale seq is queried
;;;;     through the raw reader so the refusal, not the fixture, is what a case
;;;;     observes.

(in-package #:eikonal.harness.native.compaction/tests)

(in-suite compaction-suite)

;;; ---------------------------------------------------------------------------
;;; Classifying one step
;;; ---------------------------------------------------------------------------

(test classifies-closed-and-open-single-call-steps
  (let ((closed (closed-tool-step)))
    (is (eq t (before closed :user/message)))
    (is (eq t (after closed :user/message)))
    (is (eq t (before closed :assistant/message)))
    (is (null (after closed :assistant/message)))
    (is (null (before closed :tool/result)))
    (is (eq t (after closed :tool/result))))
  (let ((open (session-create "open-tool-step")))
    (append-assistant open (vector (tool-call-block "open" "bash")))
    (is (null (tool-pairing-balanced-after
               open (aref (surface-manager-nodes (session-surface open)) 0))))))

(test requires-every-result-from-a-multiple-call-assistant-message
  (let ((session (session-create "multiple-calls")))
    (append-assistant session (vector (tool-call-block "c1" "one")
                                      (tool-call-block "c2" "two")))
    (append-tool-result session "c1")
    (append-tool-result session "c2")
    (is (null (after session :tool/result 0)))
    (is (eq t (after session :tool/result 1)))))

(test keeps-neutral-nodes-inside-an-open-pair-unbalanced-and-free-nodes-balanced
  (let ((mid-step (session-create "neutral-mid-step")))
    (append-assistant mid-step (vector (tool-call-block "c1" "bash")))
    (append-user mid-step (vector (text-block "background update"))
                 (list :kind :plugin :plugin "test"))
    (append-tool-result mid-step "c1")
    (is (null (before mid-step :user/message)))
    (is (null (after mid-step :user/message))))
  (let ((free (session-create "neutral-free")))
    (append-user free (vector (text-block "idle injection")))
    (is (eq t (before free :user/message)))
    (is (eq t (after free :user/message)))))

;;; ---------------------------------------------------------------------------
;;; Surface identity
;;; ---------------------------------------------------------------------------

(test rebuilds-after-replace-and-rejects-sequences-removed-from-membership
  (let* ((session (closed-tool-step))
         (stale-tail (surface-seq session (seq-of session :tool/result))))
    (is (eq t (tool-pairing-balanced-after session stale-tail)))
    (let ((nodes (surface-manager-nodes (session-surface session))))
      (session-append session :user/message
                      (create-user-message (vector (text-block "checkpoint"))
                                           (list :kind :plugin :plugin "compact"))
                      :surface-op (make-replace-surface-op (aref nodes 0)
                                                           (aref nodes (1- (length nodes))))
                      :source-event-seqs nodes))
    (let ((checkpoint (aref (surface-manager-nodes (session-surface session)) 0)))
      (is (eq t (tool-pairing-balanced-before session checkpoint)))
      (is (eq t (tool-pairing-balanced-after session checkpoint))))
    (is (signalled-with "not found"
                        (lambda () (tool-pairing-balanced-before session stale-tail))))
    (is (signalled-with "not found"
                        (lambda () (tool-pairing-balanced-after session stale-tail))))))

(test answers-repeated-queries-from-cached-balances
  (let* ((session (closed-tool-step))
         (assistant (surface-seq session (seq-of session :assistant/message))))
    (is (null (tool-pairing-balanced-after session assistant)))
    (is (null (tool-pairing-balanced-after session assistant)))))

(test rejects-missing-seqs-before-and-after-including-an-empty-surface
  (let ((session (session-create "missing-membership")))
    (is (signalled-with "surface seq 999 not found"
                        (lambda () (tool-pairing-balanced-before session 999))))
    (is (signalled-with "surface seq 999 not found"
                        (lambda () (tool-pairing-balanced-after session 999))))
    (append-user session (vector (text-block "first node after empty cache")))
    (is (eq t (tool-pairing-balanced-after
               session (aref (surface-manager-nodes (session-surface session)) 0))))))

;;; ---------------------------------------------------------------------------
;;; Cache refresh
;;; ---------------------------------------------------------------------------
;;; The original's `does no event reads …' and `rebuilds defensively when a
;;; same-generation surface entry count regresses' cases read through a duck-typed
;;; session (`eventAt' plus a mutable `surface' getter) that this port cannot build
;;; through a session's public API.  Their observable parts are kept here: a
;;; repeated query is answered from the cache, a log-only append leaves the fold
;;; unchanged, an appended node is folded, and a replacement rebuilds.

(test answers-from-the-cache-and-folds-only-appended-nodes
  (let* ((session (closed-tool-step))
         (tail (surface-seq session (seq-of session :tool/result))))
    ;; One query fills the cache; the second is answered from it and agrees.
    (is (eq t (tool-pairing-balanced-after session tail)))
    (is (eq t (before session :user/message)))
    (is (null (after session :assistant/message)))
    ;; A log-only turn pair enters no surface, so the fold is unchanged.
    (session-append session :turn/start (list :turn 1))
    (session-append session :turn/end (list :turn 1 :reason (list :kind :completed)))
    (is (eq t (tool-pairing-balanced-after session tail)))
    ;; An appended node is folded into the existing cache.
    (append-user session (vector (text-block "tail")))
    (let ((nodes (surface-manager-nodes (session-surface session))))
      (is (eq t (tool-pairing-balanced-after session (aref nodes (1- (length nodes)))))))
    ;; A second closed pair is folded as it arrives.
    (append-assistant session (vector (tool-call-block "c2" "two")) 2 1)
    (append-tool-result session "c2" 2 1)
    (let ((nodes (surface-manager-nodes (session-surface session))))
      (is (eq t (tool-pairing-balanced-after session (aref nodes (1- (length nodes)))))))
    ;; A replacement bumps the generation, so the fold rebuilds.
    (let ((nodes (surface-manager-nodes (session-surface session))))
      (session-append session :user/message
                      (create-user-message (vector (text-block "replacement"))
                                           (list :kind :user))
                      :surface-op (make-replace-surface-op (aref nodes 0)
                                                           (aref nodes (1- (length nodes))))
                      :source-event-seqs nodes))
    (let ((replacement (aref (surface-manager-nodes (session-surface session)) 0)))
      (is (eq t (tool-pairing-balanced-after session replacement))))))

;;; ---------------------------------------------------------------------------
;;; Corrupt surfaces
;;; ---------------------------------------------------------------------------

(test throws-for-an-orphan-result-during-a-rebuild
  (let ((session (session-create "orphan-rebuild")))
    (append-tool-result session "orphan")
    (is (signalled-with "no matching tool-call"
                        (lambda () (tool-pairing-balanced-after
                                    session (aref (surface-manager-nodes
                                                   (session-surface session)) 0)))))))

(test retries-an-orphan-result-in-an-appended-tail-without-committing-partial-state
  (let ((session (session-create "orphan-tail")))
    (append-user session (vector (text-block "safe head")))
    (is (eq t (tool-pairing-balanced-after
               session (aref (surface-manager-nodes (session-surface session)) 0))))
    (append-tool-result session "orphan")
    ;; The refused tail is not committed, so the next query retries and refuses
    ;; again rather than reading a half-folded balance.
    (is (signalled-with "no matching tool-call"
                        (lambda () (tool-pairing-balanced-after
                                    session (aref (surface-manager-nodes
                                                   (session-surface session)) 1)))))
    (is (signalled-with "no matching tool-call"
                        (lambda () (tool-pairing-balanced-after
                                    session (aref (surface-manager-nodes
                                                   (session-surface session)) 1)))))))


(defun eikonal.harness.native.compaction-basic/tests::run-tests ()
  "Run core, basic, pruner, image-offload and core-compaction suites."
  (let ((core (run 'eikonal.harness.native.compaction/tests::compaction-suite))
        (basic (run 'eikonal.harness.native.compaction-basic/tests::basic-compaction-suite))
        (pruner (run 'eikonal.harness.native.compaction-tool-result-pruner/tests::pruner-suite))
        (offload (run 'eikonal.harness.native.compaction-image-offload/tests::image-offload-suite)))
    (explain! core)
    (explain! basic)
    (explain! pruner)
    (explain! offload)
    (unless (and (results-status core) (results-status basic)
                 (results-status pruner) (results-status offload))
      (error "compaction tests failed."))))
