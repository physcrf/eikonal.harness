;;;; service.lisp --- the registry's contract
;;;;
;;;; Port of `tests/service.spec.ts'.  Every case that observes the service from
;;;; the outside is portable as it stands.  The cases that observe the window
;;;; between a spawn and its publication are not, because a synchronous spawn has
;;;; no window: a backend cannot be aborted while it runs, and a name cannot be
;;;; held by a spawn that has not published.  Two of them are rewritten onto the
;;;; synchronous reading of the same contract, and each says so above itself; the
;;;; rest are recorded as dropped in LOG.MD's §七 and §八.

(in-package #:eikonal.harness.terminal.terminal/tests)

(in-suite terminal-suite)

;;; ---------------------------------------------------------------------------
;;; The backend registry
;;; ---------------------------------------------------------------------------

(test a-backend-contribution-is-released-exactly
  ;; `preserves the id brand and disposes exact backend contributions'.  The id
  ;; brand is a compile-time assertion with no runtime counterpart here, so what
  ;; is left of the case is the contribution: a disposer removes the entry it
  ;; installed and leaves a replacement registered under the same type alone.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (dispose (terminal-register-backend service (make-backend))))
    (is (equal '("stub") (terminal-list-backends service)))
    (is (signalled-with "is already registered"
                        (lambda ()
                          (terminal-register-backend service (make-backend)))))
    (let ((replacement (make-backend)))
      ;; Replacing the entry by hand is how the original states "the disposer
      ;; must delete exactly what it installed": the answer has to still name
      ;; the type, and it has to still be the replacement.
      (setf (eikonal.harness.terminal.terminal::%backends service) (list replacement))
      (funcall dispose)
      (is (equal '("stub") (terminal-list-backends service)))
      (is (eq replacement (first (eikonal.harness.terminal.terminal::%backends service)))))))

(test an-empty-backend-type-is-refused
  ;; `rejects empty backend types'.
  (let* ((ctx (boot))
         (service (terminals ctx)))
    (is (signalled-with "must be non-empty"
                        (lambda ()
                          (terminal-register-backend service (make-backend :type "")))))))

;;; ---------------------------------------------------------------------------
;;; Publication and ownership
;;; ---------------------------------------------------------------------------

(test a-spawn-publishes-only-when-the-backend-answered-and-fences-to-the-owner
  ;; `publishes only after spawn and fences every operation to the exact owner'.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (owner (register-stub-agent ctx "owner"))
         (foreign (register-stub-agent ctx "foreign")))
    (terminal-register-backend service (make-backend))
    (let* ((created (terminal-spawn service owner
                                    (list :type "stub" :name "main" :cwd "/tmp")))
           (id (terminal-session-snapshot-session-id created)))
      (is (equal (list :session-id "pty-1"
                       :name "main"
                       :type "stub"
                       :pid 123
                       :status (list :kind :running)
                       :motd "stub ready")
                 created))
      (is (terminal-has-owner-activity service owner))
      (is (= 1 (length (terminal-list service owner))))
      (is (null (terminal-list service foreign)))
      (is (signalled-with "belongs to another agent"
                          (lambda () (terminal-read service foreign id))))
      (is (signalled-with "belongs to another agent"
                          (lambda () (terminal-signal service foreign id :sigint))))
      (is (signalled-with "belongs to another agent"
                          (lambda () (terminal-kill service foreign id)))))))

(test unknown-backends-non-live-owners-duplicate-names-and-active-sends-are-refused
  ;; `rejects unknown backends, non-live owners, duplicate names, and active
  ;; sends'.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (backend (make-backend)))
    (multiple-value-bind (owner fiber) (make-stub-agent ctx "owner")
      (declare (ignore fiber))
      ;; An owner that was never published cannot be fenced to, so the refusal
      ;; arrives before the backend is even looked up.
      (is (eq :owner-not-live
              (terminal-error-code
               (signalled-condition
                (lambda () (terminal-spawn service owner (list :type "missing")))))))
      (agent-registry-register (agents ctx) ctx owner)
      (is (eq :no-backend
              (terminal-error-code
               (signalled-condition
                (lambda () (terminal-spawn service owner (list :type "missing")))))))
      (terminal-register-backend service backend)
      (let* ((created (terminal-spawn service owner (list :type "stub" :name "main")))
             (id (terminal-session-snapshot-session-id created)))
        (is (signalled-with "must be non-empty"
                            (lambda ()
                              (terminal-spawn service owner
                                              (list :type "stub" :name "")))))
        (let ((signal (make-abort-signal))
              (reason (make-condition 'simple-error :format-control "spawn aborted")))
          (abort-signal-abort signal reason)
          (is (eq reason
                  (signalled-condition
                   (lambda ()
                     (terminal-spawn service owner (list :type "stub") signal))))))
        (is (eq :duplicate-name
                (terminal-error-code
                 (signalled-condition
                  (lambda ()
                    (terminal-spawn service owner
                                    (list :type "stub" :name "main")))))))
        (let ((operation (terminal-start-send service owner id
                                              (list :text "echo hi" :submit t))))
          (is (eq :send-active
                  (terminal-error-code
                   (signalled-condition
                    (lambda ()
                      (terminal-start-send service owner id
                                           (list :text "pwd" :submit t)))))))
          (is (equal (list :delta "delta" :truncated nil)
                     (terminal-send-operation-read-output operation)))
          (is (terminal-send-operation-cancel operation))
          (is (eq :stdin-read
                  (terminal-send-result-wait-reason
                   (terminal-send-operation-done operation))))
          ;; A settled operation no longer owns the session, which is what the
          ;; original's `done.then(…)' continuation arranges.
          (let ((next (terminal-start-send service owner id
                                           (list :text "pwd" :submit t))))
            (terminal-send-operation-cancel next)
            (terminal-send-operation-done next)))
        (setf (stub-session-reject-send (first (stub-backend-sessions backend))) t)
        (is (signalled-with "send failed"
                            (lambda ()
                              (terminal-send-operation-done
                               (terminal-start-send service owner id
                                                    (list :text "bad" :submit t))))))))))

(test a-provider-failure-before-publication-leaves-nothing-published
  ;; Rewrite of `keeps independent reservations and handles provider failure
  ;; before publication'.  Two concurrent same-name reservations and the name a
  ;; pending spawn holds are exactly what a synchronous spawn cannot have, so
  ;; what is stated is the half that survives: a provider that fails publishes
  ;; nothing, leaves no activity, and a provider that succeeds is published.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (owner (register-stub-agent ctx "owner"))
         (failure (make-condition 'simple-error :format-control "provider failed")))
    (terminal-register-backend
     service (make-instance 'failing-backend :type "throwing" :failure failure))
    (is (eq failure
            (signalled-condition
             (lambda () (terminal-spawn service owner (list :type "throwing"))))))
    (is (null (terminal-has-owner-activity service owner)))
    (is (null (terminal-list service owner)))
    (terminal-register-backend service (make-backend :type "signaled"))
    (is (equal "signaled"
               (terminal-session-snapshot-type
                (terminal-spawn service owner (list :type "signaled") (make-abort-signal)))))
    (is (terminal-has-owner-activity service owner))))

(test an-absent-process-id-omits-the-member
  ;; `omits optional pid metadata when a backend has no process id'.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (owner (register-stub-agent ctx "owner")))
    (terminal-register-backend service (make-backend :type "virtual" :pid nil))
    (let ((created (terminal-spawn service owner (list :type "virtual"))))
      (is (not (plist-states-p created :pid)))
      (is (null (terminal-session-snapshot-pid created)))
      (is (plist-states-p created :motd)))))

;;; ---------------------------------------------------------------------------
;;; Retained cleanup failures
;;; ---------------------------------------------------------------------------

(test a-backend-cleanup-failure-is-retained-until-owner-disposal
  ;; `retains caller-triggered backend cleanup failure until %s disposal', owner
  ;; scope.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (owner (register-stub-agent ctx "owner"))
         (reason (make-condition 'simple-error :format-control "cancelled by caller"))
         (cleanup-failure (make-condition 'simple-error
                                          :format-control "backend cleanup failed")))
    (terminal-register-backend
     service (make-instance 'cleanup-failing-backend
                            :type "cleanup-failing"
                            :reason reason
                            :cleanup-failure cleanup-failure))
    (is (eq reason
            (signalled-condition
             (lambda ()
               (terminal-spawn service owner (list :type "cleanup-failing")
                               (make-abort-signal))))))
    (is (terminal-has-owner-activity service owner))
    (let ((disposal (signalled-condition
                     (lambda ()
                       (eikonal.harness.terminal.terminal::%dispose-owned service owner)))))
      (is (typep disposal 'terminal-lifecycle-error))
      (let ((rollback (first (terminal-aggregate-error-failures disposal))))
        (is (typep rollback 'terminal-pending-rollback-error))
        (is (equal (list cleanup-failure)
                   (terminal-aggregate-error-failures rollback)))))
    (is (null (terminal-has-owner-activity service owner)))))

(test a-backend-cleanup-failure-is-retained-until-service-disposal
  ;; `$scope disposal retains backend-side startup cleanup failure', service
  ;; scope.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (owner (register-stub-agent ctx "owner"))
         (reason (make-condition 'simple-error :format-control "cancelled by caller"))
         (cleanup-failure (make-condition 'simple-error
                                          :format-control "backend cleanup failed")))
    (terminal-register-backend
     service (make-instance 'cleanup-failing-backend
                            :type "cleanup-failing"
                            :reason reason
                            :cleanup-failure cleanup-failure))
    (is (eq reason
            (signalled-condition
             (lambda ()
               (terminal-spawn service owner (list :type "cleanup-failing")
                               (make-abort-signal))))))
    (is (terminal-has-owner-activity service owner))
    (let ((disposal (signalled-condition
                     (lambda () (eikonal.harness.terminal.terminal::%dispose-all service)))))
      (is (typep disposal 'terminal-lifecycle-error))
      (is (equal (list cleanup-failure)
                 (terminal-aggregate-error-failures
                  (first (terminal-aggregate-error-failures disposal))))))
    (is (null (terminal-has-owner-activity service owner)))))

(test a-rollback-failure-and-a-spawn-failure-are-both-reported
  ;; `reports rollback and close failures without publishing false success',
  ;; first half.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (owner (register-stub-agent ctx "owner")))
    (terminal-register-backend
     service (make-instance 'self-disposing-backend :type "bad-spawn" :service service :owner owner))
    (let ((failure (signalled-condition
                    (lambda () (terminal-spawn service owner (list :type "bad-spawn"))))))
      (is (typep failure 'terminal-spawn-rollback-error))
      (let ((causes (terminal-aggregate-error-failures failure)))
        (is (= 2 (length causes)))
        (is (typep (first causes) 'owner-not-live-error))
        (is (search "close failed" (princ-to-string (second causes))))))
    (is (eq :lifecycle
            (terminal-error-code
             (signalled-condition
              (lambda () (eikonal.harness.terminal.terminal::%dispose-owned service owner))))))))

(test a-close-failure-leaves-the-session-published
  ;; `reports rollback and close failures without publishing false success',
  ;; second half, plus the retry the cleared closing mark makes possible.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (owner (register-stub-agent ctx "next"))
         (backend (make-backend :type "bad-close")))
    (terminal-register-backend service backend)
    (let* ((created (terminal-spawn service owner (list :type "bad-close")))
           (id (terminal-session-snapshot-session-id created))
           (session (first (stub-backend-sessions backend))))
      (setf (stub-session-reject-close session) t)
      (is (signalled-with "close failed"
                          (lambda () (terminal-kill service owner id))))
      (is (= 1 (length (terminal-list service owner))))
      (setf (stub-session-reject-close session) nil)
      (is (terminal-kill service owner id))
      (is (null (terminal-list service owner))))))

;;; ---------------------------------------------------------------------------
;;; Closing
;;; ---------------------------------------------------------------------------

(test a-send-is-refused-while-the-close-it-races-is-running
  ;; Rewrite of `joins an already-running close and refuses new sends while
  ;; closing'.  There is no promise to join, so the second kill's answer has no
  ;; counterpart; the refusal is stated the only way a synchronous close can be
  ;; observed from inside itself, which is a reentrant call.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (owner (register-stub-agent ctx "owner"))
         (backend (make-backend)))
    (terminal-register-backend service backend)
    (let* ((created (terminal-spawn service owner (list :type "stub")))
           (id (terminal-session-snapshot-session-id created))
           (session (first (stub-backend-sessions backend)))
           (observed '()))
      (setf (stub-session-close-gate session)
            (lambda ()
              (setf observed
                    (list (signalled-with
                           "is closing"
                           (lambda ()
                             (terminal-start-send service owner id
                                                  (list :text "" :submit nil))))
                          (terminal-kill service owner id)))))
      (is (terminal-kill service owner id))
      (is (equal (list t nil) observed))
      (is (null (terminal-list service owner)))
      (is (signalled-with "unknown PTY session"
                          (lambda () (terminal-read service owner id)))))))

(test a-released-backend-contribution-does-not-close-published-sessions
  ;; `awaits owner cleanup and removes sessions while backend registration may
  ;; reload'.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (backend (make-backend))
         (dispose-backend (terminal-register-backend service backend)))
    (multiple-value-bind (owner fiber) (register-stub-agent ctx "owner")
      (let ((created (terminal-spawn service owner (list :type "stub"))))
        (funcall dispose-backend)
        (is (null (terminal-list-backends service)))
        (is (equal "0:0"
                   (terminal-read-result-text
                    (terminal-read service owner
                                   (terminal-session-snapshot-session-id created)))))
        (dispose-scope fiber)
        (is (equal '("PTY owner disposed")
                   (stub-session-closed (first (stub-backend-sessions backend)))))
        (is (null (terminal-list service owner)))))))

(test a-kill-is-idempotent-and-a-service-disposal-closes-every-owner
  ;; `kills idempotently and service disposal closes all owners'.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (backend (make-backend)))
    (terminal-register-backend service backend)
    (multiple-value-bind (first-owner first-fiber) (register-stub-agent ctx "first")
      (declare (ignore first-fiber))
      (multiple-value-bind (second-owner second-fiber) (register-stub-agent ctx "second")
        (declare (ignore second-fiber))
        (let ((created (terminal-spawn service first-owner (list :type "stub"))))
          (terminal-spawn service second-owner (list :type "stub"))
          (is (terminal-kill service first-owner
                             (terminal-session-snapshot-session-id created)))
          (is (equal '("model request")
                     (stub-session-closed (first (stub-backend-sessions backend)))))
          (eikonal.harness.terminal.terminal::%dispose-all service)
          (is (equal '("PTY service disposed")
                     (stub-session-closed (second (stub-backend-sessions backend)))))
          (is (eq :service-disposing
                  (terminal-error-code
                   (signalled-condition
                    (lambda ()
                      (terminal-spawn service first-owner (list :type "stub"))))))))))))

(test a-close-failure-is-aggregated-after-every-record-was-attempted
  ;; Rewrite of `aggregates service-disposal close failures after attempting
  ;; every record'.  Upstream overlaps two closes so the backend is asked once
  ;; and the second call joins the first; a synchronous close has nothing to
  ;; overlap with, so the second attempt asks the backend again.  What the case
  ;; states is the bookkeeping that survives: a failed record keeps its place and
  ;; loses its closing mark, a successful close removes it, and the count in the
  ;; sentence is the number of failures.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (owner (register-stub-agent ctx "owner"))
         (backend (make-backend)))
    (terminal-register-backend service backend)
    (terminal-spawn service owner (list :type "stub"))
    (let ((session (first (stub-backend-sessions backend))))
      (setf (stub-session-reject-close session) t)
      (is (signalled-with
           "failed to close 1 PTY session"
           (lambda ()
             (eikonal.harness.terminal.terminal::%close-records
              service (eikonal.harness.terminal.terminal::%sessions service) "test failure"))))
      (is (= 1 (length (eikonal.harness.terminal.terminal::%sessions service))))
      (setf (stub-session-reject-close session) nil)
      (eikonal.harness.terminal.terminal::%close-records
       service (eikonal.harness.terminal.terminal::%sessions service) "retry")
      (is (equal '("test failure" "retry") (stub-session-closed session)))
      (is (null (eikonal.harness.terminal.terminal::%sessions service))))))

(test a-failed-close-still-clears-the-registries-and-runs-the-owner-cleanups
  ;; `clears registries and runs owner cleanups even when a session close fails'.
  (let* ((ctx (boot))
         (service (terminals ctx))
         (owner (register-stub-agent ctx "owner"))
         (backend (make-backend)))
    (terminal-register-backend service backend)
    (terminal-spawn service owner (list :type "stub"))
    (setf (stub-session-reject-close (first (stub-backend-sessions backend))) t)
    (is (eq :lifecycle
            (terminal-error-code
             (signalled-condition
              (lambda () (eikonal.harness.terminal.terminal::%dispose-all service))))))
    (is (null (eikonal.harness.terminal.terminal::%backends service)))
    (is (zerop (hash-table-count (eikonal.harness.terminal.terminal::%owner-cleanups service))))))
