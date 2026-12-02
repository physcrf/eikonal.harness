;;;; store.lisp --- publication, teardown, and the durability checkpoint

(in-package #:eikonal.harness.native.session/tests)

(in-suite session-suite)

(test creates-sessions-and-emits-created-and-event
  (multiple-value-bind (ctx store) (mount-store)
    (let ((created '())
          (events '()))
      (context-on ctx 'session/created (lambda (session) (push session created)))
      (context-on ctx 'session/event (lambda (session event)
                                       (push (list session event) events)))
      (let ((session (create-session ctx)))
        (is (equal (list session) (reverse created)))
        (session-append session :turn/start (list :turn 1))
        (append-user session "x")
        (is (eql 2 (length events)))
        (is (eq session (first (first events))))
        (is (eq :user/message (event-type (second (first events)))))
        (is (eq session (session-store-get store (session-id session))))
        (is (equal (list session) (session-store-list store)))))))

(test rejects-duplicate-ids-and-supports-seeding
  (multiple-value-bind (ctx store) (mount-store)
    (declare (ignore store))
    (let ((a (create-session ctx "fixed")))
      (is (signalled-with "already exists" (lambda () (create-session ctx "fixed"))))
      (session-append a :turn/start (list :turn 1))
      (append-user a "q")
      (let ((forked (create-session ctx "fork" (list :seed (session-events a 0 nil :decode nil)))))
        (is (equalp (session-derive-messages a) (session-derive-messages forked)))))))

(test enter-rejects-a-stale-prepared-session
  ;; A stale prepared object must not replace the live same-id entry: its later
  ;; detach would remove the real session.
  (multiple-value-bind (ctx store) (mount-store)
    (let ((stale (session-store-prepare store "racy")))
      (let ((live (create-session ctx "racy")))
        (is (signalled-with "already exists" (lambda () (session-store-enter store ctx stale))))
        (is (eq live (session-store-get store "racy")))))))

(test prepare-enter-and-announce-register-a-session
  (multiple-value-bind (ctx store) (mount-store)
    (let ((created '()))
      (context-on ctx 'session/created (lambda (session) (push session created)))
      (let ((session (session-store-prepare store "lifecycle")))
        ;; prepare alone does not enter the store.
        (is (null (session-store-get store "lifecycle")))
        (let ((detach (session-store-enter store ctx session)))
          (is (eq session (session-store-get store "lifecycle")))
          ;; enter does not announce.
          (is (null created))
          (session-store-announce store session)
          (is (equal (list session) created))
          (funcall detach)
          ;; Idempotent: a second call cannot disturb a later same-id lifecycle.
          (funcall detach)
          (is (null (session-store-get store "lifecycle"))))))))

(test prevents-simultaneous-attachment-of-one-session-to-two-stores
  (multiple-value-bind (ctx-a store-a) (mount-store)
    (multiple-value-bind (ctx-b store-b) (mount-store)
      (let ((session (session-create "owned-key")))
        (let ((detach-a (session-store-enter store-a ctx-a session)))
          (is (signalled-with "already attached to a store"
                              (lambda () (session-store-enter store-b ctx-b session))))
          (is (eq session (session-store-get store-a "owned-key")))
          (funcall detach-a)
          (is (null (session-store-get store-a "owned-key")))
          (let ((detach-b (session-store-enter store-b ctx-b session)))
            (is (eq session (session-store-get store-b "owned-key")))
            (funcall detach-b)))))))

(test rejects-repeat-announcements
  (multiple-value-bind (ctx store) (mount-store)
    (let ((created 0)
          (disposed 0)
          (reentrant ""))
      (context-on ctx 'session/created
                  (lambda (session)
                    (incf created)
                    (setf reentrant
                          (handler-case (progn (session-store-announce store session) "")
                            (error (condition) (princ-to-string condition))))))
      (context-on ctx 'session/disposed
                  (lambda (session) (declare (ignore session)) (incf disposed)))
      (let* ((session (session-store-prepare store "once"))
             (detach (session-store-enter store ctx session)))
        (session-store-announce store session)
        (is (search "already announced" reentrant))
        (is (signalled-with "already announced"
                            (lambda () (session-store-announce store session))))
        (funcall detach)
        (is (eql 1 created))
        (is (eql 1 disposed))))))

(test defers-a-reentrant-detach-until-the-creation-dispatch-unwinds
  (multiple-value-bind (ctx store) (mount-store)
    (let ((order '()))
      (let* ((session (session-store-prepare store "reentrant-detach"))
             (detach (session-store-enter store ctx session)))
        (context-on ctx 'session/created
                    (lambda (created)
                      (push :created-first order)
                      (funcall detach)
                      (is (eq created (session-store-get store (session-id created))))))
        (context-on ctx 'session/created
                    (lambda (created)
                      (push :created-second order)
                      (is (eq created (session-store-get store (session-id created))))))
        (context-on ctx 'session/disposed
                    (lambda (disposed)
                      (push :disposed order)
                      (is (null (session-store-get store (session-id disposed))))))
        (session-store-announce store session)
        (is (equal '(:disposed :created-second :created-first) order))
        (is (null (session-store-get store "reentrant-detach")))
        (funcall detach)))))

(test pairs-a-partial-announcement-with-disposal-during-rollback
  (multiple-value-bind (ctx store) (mount-store)
    (let ((threw nil)
          (disposed '()))
      (context-on ctx 'session/disposed (lambda (session) (push session disposed)))
      (context-on ctx 'session/created
                  (lambda (session)
                    (declare (ignore session))
                    (unless threw
                      (setf threw t)
                      (error "boom created listener"))))
      ;; The throwing announcement must roll the store entry back, not leak it.
      (is (signalled-with "boom created listener" (lambda () (create-session ctx "fixed"))))
      (is (null (session-store-get store "fixed")))
      (is (equal '("fixed") (mapcar #'session-id disposed)))
      ;; A later create of the same id succeeds and its hooks are wired.
      (let ((events '()))
        (context-on ctx 'session/event
                    (lambda (session event) (declare (ignore session)) (push event events)))
        (let ((session (create-session ctx "fixed")))
          (is (eq session (session-store-get store "fixed")))
          (session-append session :turn/start (list :turn 1))
          (append-user session "hi")
          (is (eq :user/message (event-type (first events)))))))))

(test detaches-sessions-when-the-creating-fiber-is-disposed
  (multiple-value-bind (ctx store) (mount-store)
    (let ((session nil))
      (let ((fiber (in-plugin ctx (lambda (inner)
                                    (setf session (session-store-create store inner "scoped"))))))
        (is (eq session (session-store-get store "scoped")))
        (let ((observed 0))
          (context-on ctx 'session/event
                      (lambda (session event)
                        (declare (ignore session event))
                        (incf observed)))
          (fiber-dispose fiber)
          (is (null (session-store-get store "scoped")))
          ;; 0.2.1-rc.3: leaving the store does not restore an independent write
          ;; right; the tombstone refuses the append and no observer sees it.
          (is (typep (handler-case (progn (append-user session "late") nil)
                       (session-not-published-error (condition) condition))
                     'session-not-published-error))
          (is (eql 0 observed)))))))

;;; ---------------------------------------------------------------------------
;;; Headers from metadata
;;; ---------------------------------------------------------------------------

(test synthesizes-a-minimal-current-header
  (multiple-value-bind (ctx store) (mount-store)
    (declare (ignore store))
    (let ((session (create-session ctx "plain")))
      (is (eql +session-format-version+ (session-header-version (session-header session))))
      (is (equal "plain" (session-header-id (session-header session))))
      (is (null (session-header-is-seeded-p (session-header session))))
      (is (integerp (session-header-created-at (session-header session))))
      (is (null (session-header-cwd (session-header session))))
      (is (null (session-header-parent-session (session-header session)))))))

(test attaches-lineage-and-delegation-from-metadata
  (multiple-value-bind (ctx store) (mount-store)
    (declare (ignore store))
    (let ((session (create-session ctx "child" (list :meta (list :cwd "/work/project"
                                                                 :parent-session "parent")))))
      (is (eql +session-format-version+ (session-header-version (session-header session))))
      (is (equal "/work/project" (session-header-cwd (session-header session))))
      (is (equal "parent" (session-header-parent-session (session-header session))))
      (is (null (session-header-is-seeded-p (session-header session)))))
    (let ((delegated (create-session ctx "delegated-child"
                                     (list :meta (list :parent-session "parent"
                                                       :origin :subagent
                                                       :delegation-depth 2)))))
      (is (eq :subagent (session-header-origin (session-header delegated))))
      (is (eql 2 (session-header-delegation-depth (session-header delegated)))))
    (let ((preset (create-session ctx "preset-child"
                                  (list :meta (list :agent-preset "web")))))
      (is (equal "web" (session-header-agent-preset (session-header preset)))))))

(test rejects-invalid-scalar-session-metadata
  (multiple-value-bind (ctx store) (mount-store)
    (declare (ignore ctx))
    (dolist (case (list (list "not losslessly JSON-serializable"
                              (list :parent-session (lambda () 0)))
                        (list "header cwd must be a string" (list :cwd 1))
                        (list "parentSession must be a string" (list :parent-session 1))
                        (list "createdAt must be a non-negative safe integer" (list :created-at "123"))
                        (list "createdAt must be a non-negative safe integer" (list :created-at 1.5))
                        (list "createdAt must be a non-negative safe integer" (list :created-at -1))
                        (list "createdAt must be a non-negative safe integer"
                              (list :created-at (+ +max-safe+ 1)))
                        (list "isSeeded must be a boolean" (list :is-seeded :yes))
                        (list "origin must be" (list :origin :fork))
                        (list "delegationDepth must be a non-negative safe integer"
                              (list :delegation-depth "1"))
                        (list "delegationDepth must be a non-negative safe integer"
                              (list :delegation-depth 1.5))
                        (list "delegationDepth must be a non-negative safe integer"
                              (list :delegation-depth -1))
                        (list "agentPreset must be a string" (list :agent-preset 1))))
      (destructuring-bind (fragment meta) case
        (is (signalled-with fragment
                            (lambda () (session-store-prepare store "bad-meta"
                                                              (list :meta meta)))))))))

(test rejects-a-non-absolute-working-directory
  (multiple-value-bind (ctx store) (mount-store)
    (is (signalled-with "cwd must be an absolute path"
                        (lambda () (create-session ctx "rel" (list :meta (list :cwd "relative/path"))))))
    ;; The rejected session was not registered.
    (is (null (session-store-get store "rel")))))

;;; ---------------------------------------------------------------------------
;;; Containment
;;; ---------------------------------------------------------------------------

(test contains-session-event-observer-failures
  (multiple-value-bind (ctx store) (mount-store)
    (declare (ignore store))
    (capture-logger-warnings ctx)
    (let ((session (create-session ctx "contained-event"))
          (heard '())
          (committed-before-notify nil))
      (context-on ctx 'session/event
                  (lambda (observed event)
                    (setf committed-before-notify (eq event (last-event observed)))
                    (error "sync event observer")))
      (context-on ctx 'session/event
                  (lambda (session event)
                    (declare (ignore session))
                    (push event heard)))
      (let ((appended (session-append session :turn/start (list :turn 1))))
        (is (eq t committed-before-notify))
        (is (equalp (vector appended) (session-events session 0 nil :decode nil)))
        (is (equalp (vector appended) (coerce (reverse heard) 'vector)))
        (is (search "session/event listener threw: sync event observer"
                    (first (recorded-warnings))))))))

(test contains-a-reentrant-observer-append
  (multiple-value-bind (ctx store) (mount-store)
    (declare (ignore store))
    (capture-logger-warnings ctx)
    (let ((session (create-session ctx "reentrant-observer"))
          (heard '()))
      (context-on ctx 'session/event
                  (lambda (observed event)
                    (declare (ignore event))
                    (session-append observed :request/context
                                    (list :provider "mock" :model "mock"))))
      (context-on ctx 'session/event
                  (lambda (session event)
                    (declare (ignore session))
                    (push event heard)))
      (let ((appended (session-append session :turn/start (list :turn 1))))
        (is (equalp (vector appended) (session-events session 0 nil :decode nil)))
        (is (equalp (vector appended) (coerce (reverse heard) 'vector)))
        (is (search "cannot reenter while another append is being published"
                    (first (recorded-warnings))))))))

(test serializes-appends-from-a-second-thread
  ;; A background job records `job/settled' from the producer's own thread while
  ;; the turn thread appends the result of its `job_output' wait.  Before the
  ;; session lock the second append met APPEND-REENTERED and, on 2026-10-26, the
  ;; turn vanished without a `turn/end'.  The listener here holds the first
  ;; append's publication open long enough for the second thread to reach the
  ;; guard, so the test proves the wait rather than a lucky schedule.
  (multiple-value-bind (ctx store) (mount-store)
    (declare (ignore store))
    (let* ((session (create-session ctx "concurrent-append"))
           (publishing (bt:make-semaphore))
           (release (bt:make-semaphore))
           (other-error nil))
      (context-on ctx 'session/event
                  (lambda (observed event)
                    (declare (ignore observed))
                    (when (eq (event-type event) :turn/start)
                      (bt:signal-semaphore publishing)
                      (bt:wait-on-semaphore release))))
      (let ((first (bt:make-thread
                    (lambda () (session-append session :turn/start (list :turn 1)))
                    :name "append-first")))
        (bt:wait-on-semaphore publishing)
        (let ((second (bt:make-thread
                       (lambda ()
                         (handler-case
                             (session-append session :step/start
                                             (list :turn 1 :step 1))
                           (error (condition) (setf other-error condition))))
                       :name "append-second")))
          ;; Give the second thread time to reach the lock while FIRST publishes.
          (sleep 0.1)
          (bt:signal-semaphore release)
          (bt:join-thread first)
          (bt:join-thread second)))
      (is (null other-error))
      (is (equal '(:turn/start :step/start)
                 (map 'list #'event-type (session-events session 0 nil :decode nil)))))))

(test defers-detach-through-the-append-publication
  (multiple-value-bind (ctx store) (mount-store)
    (let ((order '()))
      (let* ((session (session-store-prepare store "detach-during-append"))
             (detach (session-store-enter store ctx session)))
        (context-on ctx 'internal/dispatch
                    (lambda (mode name args this-arg)
                      (declare (ignore mode this-arg))
                      (when (event-name-p name 'session/event)
                        (push (if (eq (first args) (session-store-get store "detach-during-append"))
                                  :resolve-live :resolve-detached)
                              order)
                        (funcall detach))))
        (context-on ctx 'session/event
                    (lambda (observed event)
                      (declare (ignore event))
                      (push (if (eq observed (session-store-get store "detach-during-append"))
                                :observe-live :observe-detached)
                            order)))
        (context-on ctx 'session/disposed
                    (lambda (observed)
                      (push (if (eq observed (session-store-get store "detach-during-append"))
                                :dispose-live :dispose-detached)
                            order)))
        (session-store-announce store session)
        (let ((appended (session-append session :turn/start (list :turn 1))))
          (is (equalp (vector appended) (session-events session 0 nil :decode nil)))
          (is (equal '(:dispose-detached :observe-live :resolve-live) order))
          (is (null (session-store-get store "detach-during-append"))))))))

(test contains-session-disposed-listener-failures
  (multiple-value-bind (ctx store) (mount-store)
    (capture-logger-warnings ctx)
    (let ((heard '()))
      (context-on ctx 'session/disposed
                  (lambda (session) (declare (ignore session)) (error "sync disposed")))
      (context-on ctx 'session/disposed
                  (lambda (session) (push (session-id session) heard)))
      ;; An unannounced session has no disposal edge to emit.
      (let ((detach (session-store-enter store ctx (session-store-prepare store "never-announced"))))
        (funcall detach)
        (is (null heard)))
      (let* ((announced (session-store-prepare store "contained-disposal"))
             (detach (session-store-enter store ctx announced)))
        (session-store-announce store announced)
        (funcall detach)
        (is (equal '("contained-disposal") heard))
        (is (search "session/disposed listener threw: sync disposed"
                    (first (recorded-warnings))))))))

;;; ---------------------------------------------------------------------------
;;; The durability checkpoint
;;; ---------------------------------------------------------------------------

(test flush-reports-whether-a-listener-participated
  (multiple-value-bind (ctx store) (mount-store)
    (let ((session (create-session ctx)))
      (is (null (session-store-flush store session)))
      (let ((flushed '()))
        (context-on ctx 'session/flush (lambda (current) (push current flushed)))
        (is (session-store-flush store session))
        (is (equal (list session) flushed))))))

(test flush-runs-every-listener-and-signals-the-first-failure
  (multiple-value-bind (ctx store) (mount-store)
    (let ((session (create-session ctx))
          (flushed '()))
      (context-on ctx 'session/flush
                  (lambda (current) (declare (ignore current)) (error "disk full")))
      (context-on ctx 'session/flush (lambda (current) (push current flushed)))
      (is (signalled-with "disk full" (lambda () (session-store-flush store session))))
      (is (equal (list session) flushed)))))

(test flush-rejects-a-session-that-is-not-live
  (multiple-value-bind (ctx store) (mount-store)
    (is (signalled-with "not live in this store"
                        (lambda () (session-store-flush store (session-store-prepare store)))))
    (let* ((session (session-store-prepare store "detached-later"))
           (detach (session-store-enter store ctx session)))
      (session-store-flush store session)
      (funcall detach)
      (is (signalled-with "not live in this store"
                          (lambda () (session-store-flush store session)))))))

;;; ---------------------------------------------------------------------------
;;; Preparation lifetimes
;;; ---------------------------------------------------------------------------

(test a-preparation-releases-provider-state-once
  (let ((releases 0)
        (session (session-create "prepared")))
    (let ((preparation (make-session-preparation session (lambda () (incf releases)))))
      (is (eq session (session-preparation-session preparation)))
      (is (eql 0 releases))
      (session-preparation-dispose preparation)
      (session-preparation-dispose preparation)
      (is (eql 1 releases)))
    ;; A preparation with no provider state disposes harmlessly.
    (session-preparation-dispose (make-session-preparation session))
    (is (eql 1 releases))))

(test contains-internal-dispatch-failure-after-session-detachment
  (multiple-value-bind (ctx store) (mount-store)
    (capture-logger-warnings ctx)
    (let ((heard '()))
      (cordis:context-on ctx 'internal/dispatch
                         (lambda (mode name args this-arg)
                           (declare (ignore mode args this-arg))
                           (when (event-name-p name 'session/disposed)
                             (error "disposed dispatch instrumentation"))))
      (cordis:context-on ctx 'session/disposed (lambda (session) (push session heard)))
      (let* ((session (session-store-prepare store "disposed-dispatch"))
             (detach (session-store-enter store ctx session)))
        (session-store-announce store session)
        (funcall detach)
        (is (null (session-store-get store "disposed-dispatch")))
        (is (null heard))
        (is (search "session/disposed dispatch threw"
                    (first (recorded-warnings))))))))

(test does-not-let-internal-dispatch-replace-the-disposed-tuple
  ;; The dispatch tuple and the listener tuple are separate lists, as they are in
  ;; the original: framework instrumentation is handed the first and may rewrite
  ;; it, and an observer must not have the disposed session substituted under it.
  (multiple-value-bind (ctx store) (mount-store)
    (let ((heard '()))
      (cordis:context-on ctx 'internal/dispatch
                         (lambda (mode name args this-arg)
                           (declare (ignore mode this-arg))
                           (when (event-name-p name 'session/disposed)
                             (setf (car args) (session-create "replacement")))))
      (cordis:context-on ctx 'session/disposed (lambda (session) (push session heard)))
      (let* ((session (session-store-prepare store "fixed-disposed-tuple"))
             (detach (session-store-enter store ctx session)))
        (session-store-announce store session)
        (funcall detach)
        (is (eql 1 (length heard)))
        (is (eq session (first heard)))))))

;;; ---------------------------------------------------------------------------
;;; The inherited cut of a restored session
;;; ---------------------------------------------------------------------------

(test reads-a-restore-without-an-inherited-cut
  ;; Storage that carries no cut is a header with no seed history, so it proceeds
  ;; with 0.  A header that claims a seeded lineage without one refuses, with the
  ;; message that names the missing cut rather than one about the offset.
  (multiple-value-bind (ctx store) (mount-store)
    (declare (ignore ctx))
    (is (eql 0 (session-inherited-event-count
               (session-store-prepare store "no-cut"
                                      (list :seed (vector)
                                            :meta (header-for "no-cut")
                                            :event-state :detached)))))
    (is (signalled-with "seeded session requires an inherited event count"
                        (lambda () (session-store-prepare
                                    store "no-cut-seeded"
                                    (list :seed (vector)
                                          :meta (header-for "no-cut-seeded" :is-seeded t)
                                          :event-state :detached))))))
  ;; The same two answers on the direct restore path.
  (is (eql 0 (session-inherited-event-count
              (session-from-restore "no-cut-direct" (vector) (header-for "no-cut-direct")
                                    nil :detached))))
  (is (signalled-with "seeded session requires an inherited event count"
                      (lambda () (session-from-restore
                                  "no-cut-direct-seeded" (vector)
                                  (header-for "no-cut-direct-seeded" :is-seeded t)
                                  nil :detached)))))

(test writes-the-seeded-flag-as-a-json-boolean
  ;; What the store publishes is what a persistence plugin serializes, so the flag
  ;; has to be a value JSON holds as a boolean — NIL, which is written false, and
  ;; never JSON null, which is the symbol NULL and which the header validation
  ;; refuses.
  (multiple-value-bind (ctx store) (mount-store)
    (let* ((session (create-session ctx "flag-false"))
           (serialized (eikonal.harness.util.json:json-stringify (session-header session))))
      (is (null (getf (session-header session) :is-seeded)))
      (is (search "\"is-seeded\":false" serialized))
      (is (null (search "\"is-seeded\":null" serialized))))
    (let ((seeded (create-session ctx "flag-true"
                                  (list :seed (vector)
                                        :inherited-event-count 0
                                        :meta (list :is-seeded t)))))
      (is (eq t (getf (session-header seeded) :is-seeded))))
    ;; A metadata flag that is not a boolean is carried to the header validation,
    ;; which is where the original refuses it.
    (is (signalled-with "isSeeded must be a boolean"
                        (lambda () (session-store-prepare
                                    store "flag-bad" (list :meta (list :is-seeded :yes))))))))

(test reads-the-creation-time-by-presence
  ;; `??' replaces null and `undefined' and nothing else, so a meta that states a
  ;; false creation time is not silently given the clock: the false reaches the
  ;; header and the header validation refuses it, exactly where the original
  ;; leaves it.  An absent time and a stated null both mean now.
  (multiple-value-bind (ctx store) (mount-store)
    (declare (ignore ctx))
    (is (signalled-with "createdAt must be a non-negative safe integer"
                        (lambda () (session-store-prepare
                                    store "created-at-false"
                                    (list :meta (list :created-at nil))))))
    (let ((session (session-store-prepare store "created-at-null"
                                          (list :meta (list :created-at 'null)))))
      (is (numberp (getf (session-header session) :created-at))))))
