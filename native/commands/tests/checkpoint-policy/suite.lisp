;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of `packages/session/session-checkpoint-policy/tests/session-checkpoint-policy.spec.ts'.
;;;; One fixture mounts the composition every case drives — the prompt registry,
;;;; the session store, the persistence seam, the tool registry, and the model
;;;; runtime — over a fresh context, and each case installs its own listeners and
;;;; adapter before exercising a boundary.  Upstream's `crash-recovery.e2e.ts'
;;;; spawns a child process and SIGKILLs it at a failpoint to prove hard-crash
;;;; recovery; that belongs to the durable backend's own level
;;;; (EIKONAL.HARNESS.NATIVE.SESSION-PERSISTENCE-JSONL) and is not ported here.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A checkpoint is a synchronous call
;;;;     The original proves ordering with a `Promise.withResolvers' gate: it
;;;;     starts the work, asserts the flush has begun, then releases the gate.
;;;;     There is no interleaving here — the flush listener runs to completion in
;;;;     the caller's stack frame — so a recorded order shows the same fact, and
;;;;     the "cancellation lands during the checkpoint" case is staged by the
;;;;     flush listener itself aborting the caller's signal.
;;;;
;;;;   The adapter records its dispatch through a closure
;;;;     The original's `RecordingAdapter' holds the shared `order' array.  A
;;;;     Common Lisp closure that pushes into the case's own list says the same
;;;;     thing without the adapter owning a mutable list.
;;;;
;;;;   There is no loader-unwrap case
;;;;     The original's last case checks `'default' in module' and the Loader's
;;;;     `unwrapExports'.  A DEFPLUGIN registers its metadata on the name symbol,
;;;;     so the name, inject list, and callback are read from the plugin spec
;;;;     instead.

(in-package #:eikonal.harness.native.checkpoint-policy/tests)

(def-suite session-checkpoint-policy-suite
  :description "The semantic durability checkpoints: the request, tool, and step boundaries, their fail-closed behavior, and disposal.")

(in-suite session-checkpoint-policy-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting the composition
;;; ---------------------------------------------------------------------------
;;; Cordis records a startup failure on the fiber instead of signalling out of
;;; the load, so a case that means to observe one calls FIBER-AWAIT, which
;;; rethrows it.

(defun load-plugin (ctx plugin &optional config)
  "Mount PLUGIN under CTX through the native host, answering its scope fiber."
  (eikonal.harness.util.test-support:mount-test-plugin ctx plugin config))


(defun mount-policy (ctx)
  "Mount the checkpoint policy as the native service, as the tree's row does."
  (eikonal.harness.util.test-support:mount-test-plugin ctx 'native-context-plugin (list :services
         (list (make-checkpoint-policy
                :store (context-get ctx +sessions-service-name+)
                :on (host:listener-capability ctx)))
         :provide nil)))

(defun mount-persistence-seam (ctx)
  "Mount the bare native persistence seam under its consumer key.

The cases only need the seam's presence, so none opens a handle through it; the
base class answers every unimplemented operation with its refusal."
  (eikonal.harness.util.test-support:mount-test-plugin ctx 'native-context-plugin (list :services (list (make-session-persistence))
         :provide (list (cons :session-persistence
                              +session-persistence-service-name+)))))

(defun dependencies ()
  "A fresh context with the four services the policy injects, and no policy.

The prompt registry is mounted first because the tool registry injects it; the
session store and the persistence seam carry no injected dependency.  The
persistence seam is the bare base class: these cases only need its presence, so
none opens a handle through it."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx :configuration '())
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (mount-persistence-seam ctx)
    (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
    (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx)
    ctx))

(defun mounted ()
  "A fresh context with the four services and the checkpoint policy installed."
  (let ((ctx (dependencies)))
    (mount-policy ctx)
    ctx))

(defun store-of (ctx)
  "The session store CTX provides, read by the name a consumer would use."
  (context-get ctx +sessions-service-name+))

(defun registry-of (ctx)
  "The tool registry CTX provides."
  (context-get ctx +tool-runtime-service-name+))

(defun create-session (ctx id)
  "Create a session named ID through CTX's store, owned by CTX's fiber."
  (session-store-create (store-of ctx) ctx id))

(defun make-agent (ctx session)
  "A minimal agent carrying SESSION, which is all the policy reads."
  (make-instance 'agent :id "checkpoint-agent" :session session :inbox nil :ctx ctx))

(defun register (ctx definition)
  "Register DEFINITION through CTX's registry."
  (tool-runtime-register (registry-of ctx) ctx definition))

(defun call-tool (ctx name &key agent parent (signal (make-abort-signal))
                              (arguments +empty-object+))
  "Execute NAME through CTX's registry and answer the final result."
  (tool-runtime-execute
   (registry-of ctx)
   (append (list :call-id "c1" :name name :arguments arguments :signal signal)
           (when agent (list :agent agent))
           (when parent (list :parent parent)))))

(defun body-tool (name record)
  "A tool whose body records `tool' through RECORD and answers a success result.

RECORD is a closure, not the list itself: a case's `order' is a lexical variable,
and pushing into a parameter rebinds only the parameter."
  (define-content-tool-fixture
    (list :name name
          :description "side effect"
          :parameters +empty-object+
          :execute (lambda (args exec)
                     (declare (ignore args exec))
                     (funcall record "tool")
                     (vector (list :type :text :text "done"))))))

(defun text-of (result)
  "RESULT's first text block's text."
  (getf (first (coerce (getf result :content) 'list)) :text))

(defclass recording-adapter (llm-adapter)
  ((record :initarg :record :reader recording-adapter-record))
  (:documentation
   "An adapter that records its dispatch, then answers a stop finish chunk.

The case's own closure does the recording, so the adapter owns no mutable list —
which is what lets a case keep its `order' in a lexical variable."))

(defmethod adapter-stream ((adapter recording-adapter) options &key on-chunk)
  "Record that the adapter was reached and answer a terminal stop chunk."
  (declare (ignore options))
  (funcall (recording-adapter-record adapter) "adapter")
  (vector (list :type :finish :reason (list :kind :stop))))

;;; ---------------------------------------------------------------------------
;;; The request boundary
;;; ---------------------------------------------------------------------------

(test awaits-the-live-session-checkpoint-before-the-downstream-stream
  (let* ((ctx (mounted))
         (session (create-session ctx "request-checkpoint"))
         (order '()))
    (context-on ctx 'session/flush
                (lambda (current)
                  (declare (ignore current))
                  (push "flush:start" order)
                  (push "flush:end" order)))
    (llm-register-adapter ctx (list "mock")
                          (make-instance 'recording-adapter
                                         :record (lambda (entry) (push entry order))))
    (llm-stream ctx (list :provider "mock" :model "mock" :messages #()
                          :session-id (session-id session)))
    (is (equal '("flush:start" "flush:end" "adapter") (reverse order)))))

(test delegates-a-request-without-a-live-session-without-checkpointing
  (let* ((ctx (mounted))
         (order '()))
    (context-on ctx 'session/flush
                (lambda (current) (declare (ignore current)) (push "flush" order)))
    (llm-register-adapter ctx (list "mock")
                          (make-instance 'recording-adapter
                                         :record (lambda (entry) (push entry order))))
    (llm-stream ctx (list :provider "mock" :model "mock" :messages #()))
    (is (equal '("adapter") (reverse order)))))

(test delegates-an-already-detached-session-id-without-checkpointing
  (let* ((ctx (mounted))
         (order '()))
    (context-on ctx 'session/flush
                (lambda (current) (declare (ignore current)) (push "flush" order)))
    (llm-register-adapter ctx (list "mock")
                          (make-instance 'recording-adapter
                                         :record (lambda (entry) (push entry order))))
    (llm-stream ctx (list :provider "mock" :model "mock" :messages #()
                          :session-id "detached"))
    (is (equal '("adapter") (reverse order)))))

(test retries-a-transient-checkpoint-failure-once
  (let* ((ctx (mounted))
         (session (create-session ctx "request-retry"))
         (attempts 0))
    (context-on ctx 'session/flush
                (lambda (current)
                  (declare (ignore current))
                  (incf attempts)
                  (when (= 1 attempts)
                    (error "transient disk hiccup"))))
    (llm-register-adapter ctx (list "mock")
                          (make-instance 'recording-adapter
                                         :record (lambda (entry) (declare (ignore entry)) nil)))
    (llm-stream ctx (list :provider "mock" :model "mock" :messages #()
                          :session-id (session-id session)))
    (is (eql 2 attempts))))

(test does-not-dispatch-the-adapter-when-the-checkpoint-rejects
  (let* ((ctx (mounted))
         (session (create-session ctx "request-failure"))
         (order '())
         (condition
           (handler-case
               (progn
                 (context-on ctx 'session/flush
                             (lambda (current)
                               (declare (ignore current))
                               (error "disk unavailable")))
                 (llm-register-adapter ctx (list "mock")
                                       (make-instance 'recording-adapter
                                                      :record (lambda (entry) (push entry order))))
                 (llm-stream ctx (list :provider "mock" :model "mock" :messages #()
                                       :session-id (session-id session)))
                 nil)
             (error (condition) condition))))
    (is (not (null condition)))
    (is (search "disk unavailable" (princ-to-string condition)))
    (is (null order))))

;;; ---------------------------------------------------------------------------
;;; The tool boundary
;;; ---------------------------------------------------------------------------

(test awaits-the-checkpoint-before-a-top-level-tool-body
  (let* ((ctx (mounted))
         (session (create-session ctx "tool-checkpoint"))
         (agent (make-agent ctx session))
         (order '()))
    (context-on ctx 'session/flush
                (lambda (current)
                  (declare (ignore current))
                  (push "flush:start" order)
                  (push "flush:end" order)))
    (register ctx (body-tool "write" (lambda (entry) (push entry order))))
    (let ((result (call-tool ctx "write" :agent agent)))
      (is (not (getf result :is-error)))
      (is (equal "done" (text-of result)))
      (is (equal '("flush:start" "flush:end" "tool") (reverse order))))))

(test does-not-dispatch-when-cancellation-lands-during-the-tool-checkpoint
  (let* ((ctx (mounted))
         (session (create-session ctx "tool-checkpoint-cancel"))
         (agent (make-agent ctx session))
         (signal (make-abort-signal))
         (order '()))
    (context-on ctx 'session/flush
                (lambda (current)
                  (declare (ignore current))
                  (push "flush:start" order)
                  (abort-signal-abort signal 'cancelled-during-checkpoint)
                  (push "flush:end" order)))
    (register ctx (body-tool "write" (lambda (entry) (push entry order))))
    (let ((result (call-tool ctx "write" :agent agent :signal signal)))
      (is (getf result :is-error))
      (is (equal "Error: tool call aborted before dispatch" (text-of result)))
      (is (equal (list :message "tool call aborted before dispatch"
                       :info (list :name "AbortError" :code +tool-aborted-before-dispatch+))
                 (getf result :error)))
      (is (equal '("flush:start" "flush:end") (reverse order))))))

(test turns-a-rejected-checkpoint-into-an-error-result-without-running-the-body
  (let* ((ctx (mounted))
         (session (create-session ctx "tool-failure"))
         (agent (make-agent ctx session))
         (ran nil))
    (context-on ctx 'session/flush
                (lambda (current) (declare (ignore current)) (error "disk unavailable")))
    (register ctx
              (define-content-tool-fixture
                (list :name "write"
                      :description "side effect"
                      :parameters +empty-object+
                      :execute (lambda (args exec)
                                 (declare (ignore args exec))
                                 (setf ran t)
                                 (vector (list :type :text :text "done"))))))
    (let ((result (call-tool ctx "write" :agent agent)))
      (is (getf result :is-error))
      (is (equal "Error: disk unavailable" (text-of result)))
      (is (not ran)))))

(test reuses-the-outer-checkpoint-for-a-nested-tool-dispatch
  (let* ((ctx (mounted))
         (session (create-session ctx "nested-tool"))
         (agent (make-agent ctx session))
         (flushes 0))
    (context-on ctx 'session/flush
                (lambda (current) (declare (ignore current)) (incf flushes)))
    (register ctx
              (define-content-tool-fixture
                (list :name "nested"
                      :description "nested"
                      :parameters +empty-object+
                      :execute (lambda (args exec)
                                 (declare (ignore args exec))
                                 (vector (list :type :text :text "ok"))))))
    (call-tool ctx "nested" :agent agent :parent "outer")
    (is (eql 0 flushes))))

;;; ---------------------------------------------------------------------------
;;; The step boundary
;;; ---------------------------------------------------------------------------

(test checkpoints-during-pre-step-processing
  (let* ((ctx (mounted))
         (session (create-session ctx "post-step"))
         (agent (make-agent ctx session))
         (flushed '()))
    (context-on ctx 'session/flush
                (lambda (current) (push (session-id current) flushed)))
    (agent-dispatch-waterfall
     (agent-events ctx agent) 'agent/pre-step
     (list :messages #() :turn 1 :step 1 :signal (make-abort-signal))
     (lambda () (list :kind :enter :messages #())))
    (is (equal (list (session-id session)) (reverse flushed)))))

;;; ---------------------------------------------------------------------------
;;; Lifecycle
;;; ---------------------------------------------------------------------------

(test removes-its-wrappers-when-the-owning-fiber-is-disposed
  (let* ((ctx (dependencies))
         (session (create-session ctx "disposed-policy"))
         (flushes 0))
    (context-on ctx 'session/flush
                (lambda (current) (declare (ignore current)) (incf flushes)))
    (llm-register-adapter ctx (list "mock")
                          (make-instance 'recording-adapter
                                         :record (lambda (entry) (declare (ignore entry)))))
    (let ((fiber (mount-policy ctx)))
      (llm-stream ctx (list :provider "mock" :model "mock" :messages #()
                            :session-id (session-id session)))
      (is (eql 1 flushes))
      (fiber-dispose fiber)
      (llm-stream ctx (list :provider "mock" :model "mock" :messages #()
                            :session-id (session-id session)))
      (is (eql 1 flushes)))))

;;; ---------------------------------------------------------------------------
;;; The metadata
;;; ---------------------------------------------------------------------------

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests session-checkpoint-policy-suite "Harness session checkpoint policy suite Common Lisp port")

(test a-handler-can-skip-the-failed-checkpoint
  ;; recovery-policies.md's skip-checkpoint row: no default policy, but the
  ;; restart must be visible to a host handler and skipping must let the request
  ;; proceed (this is the documented "host decides" branch).
  (let* ((ctx (mounted))
         (session (create-session ctx "request-skip"))
         (order '()))
    (context-on ctx 'session/flush
                (lambda (current)
                  (declare (ignore current))
                  (error "disk unavailable")))
    (llm-register-adapter ctx (list "mock")
                          (make-instance 'recording-adapter
                                         :record (lambda (entry) (push entry order))))
    (handler-bind
        ((error (lambda (condition)
                  (declare (ignore condition))
                  (let ((restart (find-restart 'skip-checkpoint)))
                    (when restart (invoke-restart restart))))))
      (llm-stream ctx (list :provider "mock" :model "mock" :messages #()
                            :session-id (session-id session))))
    (is (plusp (length order)))))
