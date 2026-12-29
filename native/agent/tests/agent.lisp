;;;; agent.lisp --- the registry, its publication lifecycle, and the dispatcher
;;;;
;;;; Port of tests/agent.spec.ts, thirteen of its seventeen cases.  Four have no
;;;; counterpart and are recorded in log.md:
;;;;
;;;;   the typert lookup/context registration  — the protocol package is not ported
;;;;   awaiting each creation listener          — a Common Lisp listener cannot await
;;;;   containing returned-promise rejections   — there are no promises
;;;;   canonicalizing a traced Service          — there are no Cordis shadows
;;;;   the typed cancellation cause             — a type-level assertion, no runtime
;;;;
;;;; The factory case that checks the caller's context keeps its point without the
;;;; fiber identity comparison: the port passes the caller's context explicitly, so
;;;; the case asserts the factory saw exactly that context.

(in-package #:eikonal.harness.native.agent/tests)

(in-suite agent-suite)

(defun record-lifecycle (ctx)
  "Record CTX's lifecycle events and answer a reader of what was recorded.

A reader closure rather than a list the caller passes in, because `push' rebinds
the variable it is given: a helper that took the caller's list as an argument
would collect into its own parameter and leave the caller's binding untouched.

Both listeners end with NIL because `agent/created' is a SERIAL dispatch: a
listener whose return value is non-NIL bails the chain and starves the ones
behind it.  Upstream writes `void lifecycle.push(...)' for exactly this reason."
  (let ((entries '()))
    (host:context-on ctx 'agent/created
                       (lambda (payload)
                         (push (format nil "created:~a" (agent-id (getf payload :agent)))
                               entries)
                         nil))
    (host:context-on ctx 'agent/disposed
                       (lambda (payload)
                         (push (format nil "disposed:~a" (agent-id (getf payload :agent)))
                               entries)
                         nil))
    (lambda () (reverse entries))))

(test registers-exact-entries-emits-lifecycle-events-and-unregisters-on-owner-disposal
  (let* ((ctx (booted))
         (registry (agents ctx))
         (lifecycle (record-lifecycle ctx)))
    (let* ((agent (stub-agent "a1"))
           (dispose (agent-registry-register registry ctx agent)))
      (is (eq agent (agent-registry-get registry "a1")))
      (is (same (list agent) (agent-registry-list registry)))
      (is (same (list agent) (agent-registry-roots registry)))
      (is (signalled-with "already registered"
                          (lambda () (agent-registry-register registry ctx (stub-agent "a1")))))
      (funcall dispose)
      (is (null (agent-registry-get registry "a1")))
      (is (equal '("created:a1" "disposed:a1") (funcall lifecycle))))))

(test rejects-an-agent-whose-registry-and-session-identities-differ
  (let* ((ctx (booted))
         (registry (agents ctx))
         (agent (stub-agent "agent-id" (session-create "session-id"))))
    (is (signalled-with "agent id \"agent-id\" does not match session id \"session-id\""
                        (lambda () (agent-registry-enter registry agent nil))))
    (is (null (agent-registry-list registry)))))

(test tracks-runtime-creator-ownership-separately-from-registry-order
  (let* ((ctx (booted))
         (registry (agents ctx))
         (root (stub-agent "root"))
         (child (stub-agent "child"))
         (detach-root (agent-registry-enter registry root nil)))
    (agent-registry-announce registry root :startup)
    (let ((detach-child (agent-registry-enter registry child root)))
      (agent-registry-announce registry child :startup)
      (is (same (list root child) (agent-registry-list registry)))
      (is (same (list root) (agent-registry-roots registry)))
      (is (agent-registry-is-owned-by registry "child" root))
      (is (not (agent-registry-is-owned-by registry "root" root)))
      (is (not (agent-registry-is-owned-by registry "missing" root)))
      (funcall detach-child)
      (is (not (agent-registry-is-owned-by registry "child" root))))
    (funcall detach-root)))

(test concurrent-entries-publish-one-exact-id
  "Two creates racing for one id: exactly one entry publishes and the other is refused."
  (let* ((ctx (booted))
         (registry (agents ctx))
         (count 2)
         (start (eikonal.harness.threads:make-semaphore
                 :name "agent id race"))
         (lock (eikonal.harness.threads:make-mutex
                :name "agent id race results"))
         (winners '())
         (errors '())
         (threads
           (loop repeat count
                 collect (eikonal.harness.threads:make-thread
                          (lambda ()
                            (eikonal.harness.threads:wait-on-semaphore start)
                            (handler-case
                                (let ((detach (agent-registry-enter
                                               registry (stub-agent "same-id") nil)))
                                  (eikonal.harness.threads:with-mutex (lock)
                                    (push detach winners)))
                              (error (condition)
                                (eikonal.harness.threads:with-mutex (lock)
                                  (push condition errors)))))))))
    (eikonal.harness.threads:signal-semaphore start :count count)
    (dolist (thread threads)
      (eikonal.harness.threads:join-thread thread :timeout 10))
    (is (= 1 (length winners)))
    (is (= 1 (length errors)))
    (is (some (lambda (condition)
                (search "already registered" (princ-to-string condition)))
              errors))
    (is (= 1 (length (agent-registry-list registry))))
    (funcall (first winners))
    (is (null (agent-registry-list registry)))))

(test concurrent-distinct-entries-keep-every-order-member
  "Distinct creates and detaches racing across threads lose neither entries nor order members."
  (let* ((ctx (booted))
         (registry (agents ctx))
         (count 24)
         (ids (loop for index below count
                    collect (format nil "concurrent-~d" index)))
         (start (eikonal.harness.threads:make-semaphore
                 :name "agent enters"))
         (lock (eikonal.harness.threads:make-mutex
                :name "agent enters results"))
         (detaches '())
         (errors '())
         (threads
           (loop for id in ids
                 collect (let ((id id))
                           (eikonal.harness.threads:make-thread
                            (lambda ()
                              (eikonal.harness.threads:wait-on-semaphore start)
                              (handler-case
                                  (let ((detach (agent-registry-enter
                                                 registry (stub-agent id) nil)))
                                    (eikonal.harness.threads:with-mutex (lock)
                                      (push detach detaches)))
                                (error (condition)
                                  (eikonal.harness.threads:with-mutex (lock)
                                    (push condition errors))))))))))
    (eikonal.harness.threads:signal-semaphore start :count count)
    (dolist (thread threads)
      (eikonal.harness.threads:join-thread thread :timeout 10))
    (is (null errors))
    (is (= count (length detaches)))
    (is (= count (length (agent-registry-list registry))))
    (is (null (set-difference
               (sort (copy-list ids) #'string<)
               (mapcar #'agent-id (agent-registry-list registry))
               :test #'equal)))
    (let* ((detach-start (eikonal.harness.threads:make-semaphore
                          :name "agent detaches"))
           (removers
            (loop for detach in detaches
                  collect (let ((detach detach))
                            (eikonal.harness.threads:make-thread
                             (lambda ()
                               (eikonal.harness.threads:wait-on-semaphore detach-start)
                               (funcall detach)))))))
      (eikonal.harness.threads:signal-semaphore detach-start :count count)
      (dolist (thread removers)
        (eikonal.harness.threads:join-thread thread :timeout 10)))
    (is (null (agent-registry-list registry)))))

(test rolls-an-entry-back-and-pairs-a-partially-delivered-creation-when-a-listener-throws
  (let* ((ctx (booted))
         (registry (agents ctx))
         (lifecycle (record-lifecycle ctx)))
    (host:context-on ctx 'agent/created
                       (lambda (payload)
                         (declare (ignore payload))
                         (error "creation veto")))
    (is (signalled-with "creation veto"
                        (lambda () (agent-registry-register registry ctx (stub-agent "vetoed")))))
    (is (null (agent-registry-get registry "vetoed")))
    (is (equal '("created:vetoed" "disposed:vetoed") (funcall lifecycle)))))

(test rolls-back-a-creation-failure-and-contains-every-disposal-listener-failure
  (let* ((ctx (booted))
         (registry (agents ctx))
         (heard '()))
    (capture-logger-warnings ctx)
    (host:context-on ctx 'agent/created
                       (lambda (payload)
                         (declare (ignore payload))
                         (error "created failure")))
    (host:context-on ctx 'agent/created
                       (lambda (payload)
                         (declare (ignore payload))
                         (push "unreachable" heard)
                         nil))
    (host:context-on ctx 'agent/disposed
                       (lambda (payload)
                         (declare (ignore payload))
                         (error "disposed failure")))
    (host:context-on ctx 'agent/disposed
                       (lambda (payload)
                         (push (agent-id (getf payload :agent)) heard)))
    (is (signalled-with "created failure"
                        (lambda () (agent-registry-register registry ctx (stub-agent "contained")))))
    ;; The listener behind the failing one never ran, the disposal listener behind
    ;; the failing one did, and the entry is gone.
    (is (equal '("contained") heard))
    (is (null (agent-registry-list registry)))
    (is (warned-about-p "agent \"contained\": agent/disposed listener threw"))
    (is (warned-about-p "disposed failure"))))

(test separates-entry-from-announcement-and-stale-detach-cannot-remove-a-replacement
  (let* ((ctx (booted))
         (registry (agents ctx))
         (lifecycle (record-lifecycle ctx)))
    (let* ((first (stub-agent "split"))
           (detach-first (agent-registry-enter registry first nil)))
      (is (null (funcall lifecycle)))
      (agent-registry-announce registry first :startup)
      (is (signalled-with "already announced"
                          (lambda () (agent-registry-announce registry first :startup))))
      ;; Idempotent, and a stale capability cannot delete a later lifecycle.
      (funcall detach-first)
      (funcall detach-first)
      (let* ((replacement (stub-agent "split"))
             (detach-replacement (agent-registry-enter registry replacement nil)))
        (funcall detach-first)
        (is (eq replacement (agent-registry-get registry "split")))
        (is (signalled-with "is not live in this registry"
                            (lambda () (agent-registry-announce registry first :startup))))
        (funcall detach-replacement)
        (is (equal '("created:split" "disposed:split") (funcall lifecycle)))))))

(test defers-detach-requested-by-a-creation-listener-until-that-dispatch-unwinds
  (let* ((ctx (booted))
         (registry (agents ctx))
         (order '())
         (agent (stub-agent "reentrant"))
         (detach nil))
    (host:context-on ctx 'agent/created
                       (lambda (payload)
                         (declare (ignore payload))
                         (push (format nil "first:~a"
                                       (eq agent (agent-registry-get registry "reentrant")))
                               order)
                         (funcall detach)
                         (push (format nil "after-detach:~a"
                                       (eq agent (agent-registry-get registry "reentrant")))
                               order)
                         nil))
    (host:context-on ctx 'agent/created
                       (lambda (payload)
                         (declare (ignore payload))
                         (push (format nil "second:~a"
                                       (eq agent (agent-registry-get registry "reentrant")))
                               order)
                         nil))
    (host:context-on ctx 'agent/disposed
                       (lambda (payload)
                         (declare (ignore payload))
                         (push "disposed" order)
                         nil))
    (setf detach (agent-registry-enter registry agent nil))
    (agent-registry-announce registry agent :startup)
    (is (equal '("first:T" "after-detach:T" "second:T" "disposed") (reverse order)))
    (is (null (agent-registry-get registry "reentrant")))))

(test contains-each-synchronous-throw-from-an-emitted-listener
  (let* ((ctx (host:make-context))
         (heard '()))
    (capture-logger-warnings ctx)
    (let ((agent (stub-agent "event")))
      (host:context-on ctx 'agent/status
                         (lambda (payload)
                           (declare (ignore payload))
                           (error "sync listener")))
      (host:context-on ctx 'agent/status
                         (lambda (payload) (push (getf payload :status) heard)))
      (agent-dispatch-emit (agent-events ctx agent) 'agent/status (list :status :running))
      (is (equal '(:running) heard))
      (is (warned-about-p "agent event \"agent/status\" listener threw"))
      (is (warned-about-p "sync listener")))))

(test dispatches-serial-listeners-with-the-fused-agent-subject
  (let* ((ctx (host:make-context))
         (agent (stub-agent "serial-event"))
         (signal (make-abort-signal))
         (heard '()))
    (host:context-on ctx 'agent/turn-stopping
                       (lambda (payload)
                         (push (list (getf payload :agent)
                                     (getf payload :turn)
                                     (getf payload :signal))
                               heard)
                         nil))
    (agent-dispatch-serial (agent-events ctx agent) 'agent/turn-stopping
                           (list :turn 3 :signal signal))
    (is (equal 1 (length heard)))
    (is (eq agent (first (first heard))))
    (is (eql 3 (second (first heard))))
    (is (eq signal (third (first heard))))))

(test injects-the-fused-subject-even-when-the-payload-carries-a-conflicting-agent-field
  (let* ((ctx (host:make-context))
         (agent (stub-agent "fused-subject"))
         (other (stub-agent "payload-agent"))
         (heard '()))
    (host:context-on ctx 'agent/status
                       (lambda (payload) (push (getf payload :agent) heard)))
    (agent-dispatch-emit (agent-events ctx agent) 'agent/status
                         (list :status :running :agent other))
    (is (equal 1 (length heard)))
    (is (eq agent (first heard)))))

;;; ---------------------------------------------------------------------------
;;; The factory seam
;;; ---------------------------------------------------------------------------

(test requires-a-factory-and-delegates-through-the-calling-context
  (let* ((ctx (booted))
         (registry (agents ctx)))
    (is (signalled-with "no agent factory"
                        (lambda () (agent-registry-create registry ctx (list :session-id "s")))))
    (let ((factory (stub-factory))
          (caller nil))
      (agent-registry-set-factory registry ctx factory)
      (eikonal.harness.util.test-support:mount-test-plugin ctx (lambda (inner &optional config)
         (declare (ignore config))
         (setf caller inner)
         (agent-registry-create registry inner (list :session-id "create-s"))
         (agent-registry-resume registry inner (list :resume-session-id "resume-s"))))
      (let ((calls (factory-calls factory)))
        (is (eq caller (getf (first calls) :owner-ctx)))
        (is (eq caller (getf (second calls) :owner-ctx)))
        (is (null (getf (getf (first calls) :options) :parent-agent)))
        (is (null (getf (getf (second calls) :options) :parent-agent)))))))

(test keeps-the-runtime-parent-in-options-separately-from-the-caller-context
  (let* ((ctx (booted))
         (registry (agents ctx))
         (factory (stub-factory)))
    (agent-registry-set-factory registry ctx factory)
    (let* ((parent (stub-agent "parent"))
           (unregister (agent-registry-register registry ctx parent)))
      (agent-registry-create registry ctx (list :session-id "child" :parent-agent parent))
      (is (eq parent (getf (getf (first (factory-calls factory)) :options) :parent-agent)))
      (funcall unregister))))

(test rejects-a-second-factory-and-clears-the-slot-with-its-owner
  (let* ((ctx (booted))
         (registry (agents ctx)))
    (let ((owner (eikonal.harness.util.test-support:mount-test-plugin ctx (lambda (inner &optional config)
                    (declare (ignore config))
                    (agent-registry-set-factory registry inner (stub-factory))
                    (is (signalled-with "already registered"
                                        (lambda () (agent-registry-set-factory registry inner
                                                                                (stub-factory)))))))))
      (is (agent-registry-create registry ctx (list :session-id "before-s")))
      (host:fiber-dispose owner)
      (is (signalled-with "no agent factory"
                          (lambda () (agent-registry-create registry ctx
                                                             (list :session-id "after-s"))))))))
