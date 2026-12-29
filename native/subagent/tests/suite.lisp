;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Differences from the original:
;;;;
;;;;   A stub provider answers a run whose result is a completion
;;;;     `SubagentProvider' is a plist here, so the original's `StubProvider' class
;;;;     is a struct plus a PLIST reader.  Its `result' member is the completion
;;;;     that stands in for a promise: a stub that means to settle at a chosen
;;;;     moment asks for a deferred one, and a stub that answers a finished run
;;;;     settles it before `start' returns.
;;;;   A lifecycle listener is a function, and its receiver is explicit
;;;;     `ctx.on('subagent/start', function (info) { carrierKeyOf(this) })' reads the
;;;;     dispatching carrier off `this'.  A Common Lisp listener has no `this', so
;;;;     CORDIS passes the dispatching context as the listener's first argument,
;;;;     and the carrier identity is read from it with CARRIER-KEY-OF.
;;;;   A throwing announcement is the only contained-listener arm
;;;;     The original registers an `async' listener and a value whose `toString'
;;;;     throws, which the emitter's rejection handler and its coercion guard
;;;;     contain.  Every listener here is synchronous and `render-thrown' guards its
;;;;     own coercion, so a throwing listener is the arm that carries over.
;;;;   A failed catalog append is a parent with no session
;;;;     The original spies on `parentSession.append'.  A Common Lisp session's log
;;;;     is a structure slot, not a replaceable method, so the failing append is
;;;;     expressed by delegating from a parent whose SESSION is NIL, which is
;;;;     refused by the same call and carries the same consequences.

(in-package #:eikonal.harness.native.subagent/tests)

(def-suite subagent-suite
  :description "The subagent delegation seam: the provider registry, one-shot lifecycle publication, descriptors, discovery, and the control surface.")

(in-suite subagent-suite)

;;; ---------------------------------------------------------------------------
;;; Failure helpers
;;; ---------------------------------------------------------------------------

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error whose report names FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-code (code thunk)
  "Call THUNK and answer whether it signalled SUBAGENT-ERROR carrying CODE."
  (handler-case (progn (funcall thunk) nil)
    (subagent-error (condition) (eq (subagent-error-code condition) code))
    (error () nil)))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun load-plugin (ctx plugin &optional config)
  "Mount PLUGIN under CTX, re-signalling a failed mount and answering the fiber.

The native runtime is constructed from the services CTX already mounts and mounted
through the native host, which provides the consumer-visible key.  A plugin
this suite defines itself (the stub runtime) still loads the ordinary way."
  (if (and (symbolp plugin) (string= (symbol-name plugin) "SUBAGENT-RUNTIME"))
      (nth-value 1 (mount-native-subagent-runtime
                    ctx
                    :services (collect-subagent-services ctx)
                    :configuration config))
      (eikonal.harness.util.test-support:mount-test-plugin ctx plugin config)))

(defun service ()
  "Mount the projection registry and the subagent runtime on a fresh context.

Answers (VALUES CTX RUNTIME).  The registry is a required injection of the
runtime: its three projection units register in the constructor."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (load-plugin ctx 'subagent-runtime)
    (values ctx (subagents-of ctx))))

(defun subagents-of (ctx)
  "The subagent runtime CTX provides, read by the name a consumer would use."
  (context-get ctx +subagents-service-name+))

;;; ---------------------------------------------------------------------------
;;; Agents
;;; ---------------------------------------------------------------------------

(defun fake-parent (&optional (id "parent-1"))
  "An agent carrying only the identity the runtime reads, as the original casts `{ id }'."
  (make-instance 'agent :id id :session nil :inbox nil :ctx nil))

(defun local-agent (session)
  "A live agent over SESSION, with the members this module never reads defaulted."
  (make-instance 'agent :id (session-id session) :session session :inbox nil :ctx nil))

;;; ---------------------------------------------------------------------------
;;; Providers
;;; ---------------------------------------------------------------------------

(defparameter +all-caps+
  (make-subagent-capabilities :agent-options t :output-schema t :depth-limit t
                              :tool-filter t :persona t)
  "Every start-time capability declared, the original's ALL_CAPS.")

(defparameter +no-caps+
  (make-subagent-capabilities)
  "No start-time capability declared, the original's NO_CAPS.")

(defstruct (stub (:constructor make-stub
                                (&key name (capabilities +all-caps+)
                                      (outcome (list :output (vector (list :type :text
                                                                           :text "ok"))
                                                     :stop-reason :completed))
                                      local-agent deferred)))
  "A provider that answers a run and records what it was called with.

DEFERRED says the run's completion is left unsettled for the case to settle;
otherwise the outcome is already recorded when START returns, which is the
original's `Promise.resolve(outcome)'."
  (name "alpha")
  (capabilities +all-caps+)
  (outcome nil)
  (local-agent nil)
  (deferred nil)
  (completion (make-job-completion))
  (start-count 0)
  (last-request nil)
  (dispose-count 0)
  (dispose-failure nil))

(defun stub-provider (stub)
  "STUB as the provider plist the registry registers."
  (make-subagent-provider
   :name (stub-name stub)
   :capabilities (stub-capabilities stub)
   :inherits-parent-context nil
   :start (lambda (request)
            (incf (stub-start-count stub))
            (setf (stub-last-request stub) request)
            (let ((run (make-subagent-run
                        :run-id (format nil "child:~a:~a"
                                        (stub-name stub)
                                        (let ((parent (getf request :parent)))
                                          (and parent (agent-id parent))))
                        :local-agent (stub-local-agent stub)
                        :result (stub-completion stub)
                        :dispose (lambda ()
                                   (incf (stub-dispose-count stub))
                                   (when (stub-dispose-failure stub)
                                     (error (stub-dispose-failure stub)))
                                   nil))))
              (unless (stub-deferred stub)
                (job-completion-settle (stub-completion stub) (stub-outcome stub)))
              run))))

(defun register (runtime provider)
  "Register PROVIDER, answering the effect disposer."
  (subagent-runtime-register-provider runtime provider))

(defun base-request (&rest overrides)
  "The request every case starts from, with OVERRIDES applied in place.

OVERLAID rather than appended: a plist read with GETF answers its first
occurrence, so appending an override for a member the base already states would
leave the base's value winning."
  (let ((request (list :prompt (vector (list :type :text :text "do a thing"))
                       :parent (fake-parent)
                       :signal (make-abort-signal))))
    (loop for (key value) on overrides by #'cddr
          do (setf (getf request key) value))
    request))

;;; ---------------------------------------------------------------------------
;;; Observing events
;;; ---------------------------------------------------------------------------

(defun record-events (ctx names recorder)
  "Subscribe RECORDER to each of NAMES, which is called with the payload.

RECORDER is called as a function of one argument, the event payload, the way
every listener in this port is: there is no `this' to carry the carrier."
  (dolist (name names)
    (context-on ctx name (lambda (&rest arguments)
                           (funcall recorder (first arguments))))))

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defvar *warnings-lock*
  (eikonal.harness.threads:make-recursive-lock :name "subagent test warnings")
  "Guards *WARNINGS*: the sink may be called from a child's runner thread.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-and-error log records into *WARNINGS*.

The host logger service owns one sink, and a child context shares it, so
replacing the sink here observes what any service logging through CTX reports."
  (eikonal.harness.threads:with-recursive-lock (*warnings-lock*)
    (setf *warnings* '()))
  (setf (host:logger-service-sink (host:context-logger-service ctx))
        (lambda (message)
          (when (member (host:message-level message)
                        (list host:+log-error+ host:+log-warn+))
            (eikonal.harness.threads:with-recursive-lock (*warnings-lock*)
              (push (%message-text message) *warnings*))))))

(defun recorded-warnings ()
  "The warnings the current test's sink recorded, oldest first."
  (eikonal.harness.threads:with-recursive-lock (*warnings-lock*)
    (reverse *warnings*)))

(defun warned-about (fragment)
  "Whether the current test's sink recorded a warning naming FRAGMENT."
  (some (lambda (text) (search fragment text)) (recorded-warnings)))

;;; ---------------------------------------------------------------------------
;;; Descriptors
;;; ---------------------------------------------------------------------------

(defun descriptor-event (data)
  "One `subagent/descriptor' event carrying DATA, as the fold would replay it."
  (let ((session (session-create "descriptor-probe")))
    (session-append session :subagent/descriptor data)
    (aref (session-events session 0 nil :decode nil) 0)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status.
Every scratch directory the run created is removed afterwards; a leak is
reported and, when the suite itself passed, signalled too."
  (let ((*scratch-dirs* '())
        (passed nil)
        (leaked nil))
    (setf *warnings* '())
    (unwind-protect
         (let* ((results (run 'subagent-suite))
                (spawn (run 'eikonal.harness.native.subagent-spawn-in-process/tests::spawn-suite))
                (fork (run 'eikonal.harness.native.subagent-fork-in-process/tests::fork-suite)))
           (setf passed (and (results-status results)
                             (results-status spawn)
                             (results-status fork)))
           (explain! results)
           (explain! spawn)
           (explain! fork)
           (format t "~&~:[FAILED~;PASSED~]: Harness subagent seam Common Lisp port~%"
                   passed)
           (unless passed
             (error "The harness subagent seam test suite failed."))
           passed)
      (handler-case (remove-scratch-dirs)
        (error (condition) (setf leaked condition))))
    (when leaked
      (error "~a" leaked))
    passed))

(test reads-a-subagent-config-object
  (let ((config (make-subagent-config (list :max-depth 2 :max-active-subagents 4))))
    (is (typep config 'subagent-config))
    (is (= 2 (subagent-config-max-depth config)))
    (is (= 4 (subagent-config-max-active-subagents config)))
    (is (= 1 (subagent-config-max-depth (make-subagent-config '()))))
    (is (= 8 (subagent-config-max-active-subagents (make-subagent-config '()))))))

(test a-subagent-failure-without-a-code-is-refused-at-expansion
  (fiveam:signals error
    (macroexpand-1
     '(eikonal.harness.native.subagent::define-subagent-failure probe-error))))
