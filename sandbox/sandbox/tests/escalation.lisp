;;;; escalation.lisp --- the escalation vocabulary and choreography
;;;;
;;;; Port of tests/escalation.spec.ts.
;;;;
;;;; The strictly-wider ladder, the argument-pairing validation, the model-facing
;;;; markers, and APPROVE-ESCALATION's ordered fail-closed sequence.  Both enforcing
;;;; tool families delegate here, so the ordering and the verbatim texts are pinned
;;;; once, next to the vocabulary that owns them.

(in-package #:eikonal.harness.sandbox.sandbox/tests)

(in-suite sandbox-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defclass recording-approver (escalation-approver)
  ((outcome :initarg :outcome :reader recording-approver-outcome)
   (seen :initform '() :accessor recording-approver-seen))
  (:documentation
   "An approver that records the request and answers a fixed outcome."))

(defmethod escalation-approver-request ((approver recording-approver) request)
  (push request (recording-approver-seen approver))
  (recording-approver-outcome approver))

(defun approver (outcome)
  "A recording approver answering OUTCOME."
  (make-instance 'recording-approver :outcome outcome))

(defun escalation-request (&rest over)
  "The default escalation request, with OVER's keys taking precedence.

The overrides go FIRST because GETF answers the first occurrence, which is how the
original's trailing spread `{...defaults, ...over}' behaves."
  (append over
          (list :requested-mode :workspace-write
                :justification "the user asked to write in the workspace"
                :effective-mode :read-only
                :subject "command")))

(defun escalation-approval (&rest over)
  "The default approval ingredients, with OVER's keys taking precedence.

`:AGENT' is a symbol standing in for the calling agent: nothing in this package
reads it beyond telling a present one from an absent one."
  (append over
          (list :approver (approver :allowed-once)
                :agent 'caller-agent
                :call-id "call-1"
                :tool-name "bash")))

;;; ---------------------------------------------------------------------------
;;; The strictly-wider ladder
;;; ---------------------------------------------------------------------------

(test read-only-escalates-to-either-wider-mode-workspace-write-only-to-full-access
  (is (equalp #(:workspace-write :danger-full-access)
              (cdr (assoc :read-only +wider-modes+))))
  (is (equalp #(:danger-full-access)
              (cdr (assoc :workspace-write +wider-modes+))))
  (is (null (assoc :danger-full-access +wider-modes+))))

(test the-target-enum-is-the-closed-set-every-session-could-escalate-to
  ;; :READ-ONLY is the floor, so it is not a target.
  (is (equalp #(:workspace-write :danger-full-access) +escalation-targets+)))

;;; ---------------------------------------------------------------------------
;;; The argument pairing
;;; ---------------------------------------------------------------------------

(test accepts-neither-field-or-both-with-a-non-empty-justification
  (is (not (signals-p (lambda () (validate-escalation-args nil nil)))))
  (is (not (signals-p
            (lambda ()
              (validate-escalation-args :workspace-write
                                        "because the workspace needs it"))))))

(test rejects-one-field-without-the-other-and-a-blank-justification
  (is (signalled-with "requires a justification"
                      (lambda () (validate-escalation-args :workspace-write nil))))
  (is (signalled-with "only valid together with sandbox_permissions"
                      (lambda () (validate-escalation-args nil "orphan reason"))))
  (is (signalled-with "non-empty sentence"
                      (lambda () (validate-escalation-args :workspace-write "   ")))))

;;; ---------------------------------------------------------------------------
;;; The model-facing markers
;;; ---------------------------------------------------------------------------

(test the-denial-marker-names-the-mode
  (is (string= "[sandbox: file access denied under read-only mode]"
               (sandbox-denial-marker :read-only)))
  (is (string= "[sandbox: file access denied under workspace-write mode]"
               (sandbox-denial-marker :workspace-write))))

(test the-hint-marker-names-the-family-subject
  (is (search "retry this exact command once with sandbox_permissions"
              (escalation-hint-marker "command")))
  (is (search "retry this exact operation once with sandbox_permissions"
              (escalation-hint-marker "operation"))))

;;; ---------------------------------------------------------------------------
;;; The choreography
;;; ---------------------------------------------------------------------------

(test grants-returns-the-requested-mode-asking-through-the-approver-with-the-audit-reason
  (let* ((asked (approver :allowed-once))
         (granted (approve-escalation (escalation-request)
                                      (escalation-approval :approver asked))))
    (is (eq :workspace-write granted))
    (is (equal "escalate sandbox to workspace-write: the user asked to write in the workspace"
               (getf (first (recording-approver-seen asked)) :reason)))))

(test repeating-each-target-mode-succeeds-without-asking-for-approval
  (loop for mode across +escalation-targets+
        do (let* ((asked (approver :rejected))
                  (request (escalation-request :requested-mode mode
                                               :effective-mode mode)))
             (is (eq mode (approve-escalation request
                                              (escalation-approval :approver asked))))
             (is (null (recording-approver-seen asked)))
             ;; no approver and no agent either: repeating still needs neither
             (is (eq mode (approve-escalation request
                                              (escalation-approval :approver nil
                                                                   :agent nil)))))))

(test a-narrower-or-unsupported-target-fails-closed-without-asking
  (let* ((asked (approver :allowed-once))
         (approval (escalation-approval :approver asked)))
    (is (signalled-with "not strictly wider than this call's current \"workspace-write\" mode"
                        (lambda ()
                          (approve-escalation (escalation-request
                                               :requested-mode :read-only
                                               :effective-mode :workspace-write)
                                              approval))))
    (is (signalled-with "not strictly wider"
                        (lambda ()
                          (approve-escalation (escalation-request
                                               :requested-mode :workspace-write
                                               :effective-mode :danger-full-access)
                                              approval))))
    (is (signalled-with "not strictly wider"
                        (lambda ()
                          (approve-escalation (escalation-request
                                               :requested-mode :unknown-mode)
                                              approval))))
    (is (null (recording-approver-seen asked)))))

(test a-missing-approval-service-and-an-agent-less-call-each-fail-closed-with-distinct-text
  (is (signalled-with "no approval service is composed"
                      (lambda ()
                        (approve-escalation (escalation-request)
                                            (escalation-approval :approver nil)))))
  (is (signalled-with "no agent to route it through"
                      (lambda ()
                        (approve-escalation (escalation-request)
                                            (escalation-approval :agent nil))))))

(test maps-each-non-grant-outcome-to-its-distinct-verbatim-text
  (is (signalled-with "the user rejected escalating this operation to \"workspace-write\""
                      (lambda ()
                        (approve-escalation (escalation-request :subject "operation")
                                            (escalation-approval
                                             :approver (approver :rejected))))))
  (is (signalled-with "approval for escalating to \"workspace-write\" was cancelled"
                      (lambda ()
                        (approve-escalation (escalation-request)
                                            (escalation-approval
                                             :approver (approver :cancelled))))))
  (is (signalled-with "no approval channel is available"
                      (lambda ()
                        (approve-escalation (escalation-request)
                                            (escalation-approval
                                             :approver (approver :unavailable)))))))

(test an-outcome-outside-the-closed-union-trips-the-exhaustiveness-guard
  (is (signalled-with "unreachable variant"
                      (lambda ()
                        (approve-escalation (escalation-request)
                                            (escalation-approval
                                             :approver (approver :bogus)))))))
