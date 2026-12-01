;;;; attempt.lisp --- the browser sign-in attempt's state machine
;;;;
;;;; Port of the attempt transitions in
;;;; `packages/credentials/deepseek-account-platform/src/index.ts' and the phase
;;;; vocabulary of `packages/credentials/deepseek-account/src/types.ts'.
;;;;
;;;; Differences from the original:
;;;;   The decisions are functions over facts
;;;;     The original reads and writes an `Attempt' object while awaiting authorization
;;;;     and HTTP work.  These functions answer what a caller must do — begin, wait for
;;;;     the previous attempt, or answer the current state — so the ordering rules are
;;;;     testable without promises.
;;;;   Phases are keywords
;;;;     `:initializing', `:waiting-browser', `:exchanging', `:committing',
;;;;     `:succeeded', `:cancelled', `:expired', `:failed', as the original's union.

(in-package #:eikonal.harness.credentials.deepseek-account)

(alexandria:define-constant +attempt-phases+ '(:initializing :waiting-browser :exchanging :committing
    :succeeded :cancelled :expired :failed)
  :test #'equalp
  :documentation "Every phase a sign-in attempt passes through or ends in.")

(alexandria:define-constant +active-attempt-phases+ '(:initializing :waiting-browser :exchanging :committing)
  :test #'equalp
  :documentation "The phases in which an attempt still holds the provider.

A second start while one of these is current answers the running attempt instead of
beginning another.")

(alexandria:define-constant +account-credential-key+ "deepseek-account"
  :test #'equalp
  :documentation "The credential record this provider owns.")

(defun attempt-active-p (phase)
  "Whether PHASE is one an attempt still runs in."
  (member phase +active-attempt-phases+ :test #'eq))

(defun attempt-terminal-p (phase)
  "Whether PHASE is one an attempt ends in."
  (member phase '(:succeeded :cancelled :expired :failed) :test #'eq))

(defun attempt-phase-after-outcome (status)
  "The terminal phase an authorization outcome names."
  (if (eq status :authorized) :succeeded :cancelled))

(defun attempt-phase-after-failure (code)
  "The terminal phase a failure CODE names.

Only an expiry has its own phase; everything else shares `:failed' with the code
carried alongside, which is what the caller renders."
  (if (and (stringp code) (equal code "expired")) :expired :failed))

(defun start-sign-in-decision (state)
  "What a sign-in start does for STATE.

STATE is `(:closed-p BOOL [:attempt (:id … :phase …) :settled-p BOOL])'.  A closed
provider refuses; a running attempt answers the current state; a settled attempt is
waited for before a new one begins, and the caller re-checks afterwards because the
provider may have closed while it waited."
  (cond
    ((getf state :closed-p) (list :action :refuse))
    ((let ((attempt (getf state :attempt)))
       (and attempt (attempt-active-p (getf attempt :phase))))
     (list :action :return-current))
    ((and (getf state :attempt) (not (getf state :settled-p)))
     (list :action :wait-previous))
    (t (list :action :begin))))

(defun cancel-sign-in-decision (state)
  "What a cancellation does for STATE.

STATE is `(:attempt (:id … :phase …) :requested-id …)'.  Only the named attempt is
cancelled, and never while it commits: the credential write is already in flight, and
aborting it would leave a half-written grant."
  (let ((attempt (getf state :attempt)))
    (cond
      ((null attempt) (list :action :no-op))
      ((not (equal (getf attempt :id) (getf state :requested-id)))
       (list :action :no-op))
      ((eq (getf attempt :phase) :committing) (list :action :no-abort))
      (t (list :action :abort)))))
