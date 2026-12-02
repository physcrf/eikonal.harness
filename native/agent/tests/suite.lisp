;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.native.agent/tests)

(def-suite agent-suite
  :description "The agent registry, its dispatch, its initiator scope, and the two folds.")

(in-suite agent-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same JSON data, entry order disregarded.

EIKONAL.HARNESS.UTIL.VALUES' comparison is what the original's `toEqual' is: key order is not
part of an object's identity, and a general vector compares element-wise."
  (deep-equal-json a b))

(defun %entry-tail (plist key)
  "The cons whose car is KEY in PLIST, or NIL when PLIST states none.

`member' cannot answer this: it searches every ELEMENT, so a value that happens to
equal a key — `:text' is the value of `:type' in a content block — would be found
before the key itself.  Stepping by CDDR visits keys only."
  (loop for cell on plist by #'cddr
        when (equal key (car cell)) return cell))

(defun matches (actual expected)
  "Whether ACTUAL holds every entry EXPECTED states, recursively.

The original's `toMatchObject': an object matches when each of its own entries
matches, so a message carrying a freshly minted id still matches a notice that
states only its content and source."
  (cond ((and (vectorp expected) (vectorp actual))
         (and (= (length actual) (length expected))
              (loop for index from 0 below (length expected)
                    always (matches (aref actual index) (aref expected index)))))
        ((and (consp expected) (consp actual))
         (loop for (key value) on expected by #'cddr
               for tail = (%entry-tail actual key)
               always (and tail (matches (second tail) value))))
        (t (deep-equal-json actual expected))))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The original matches its failures by message, because the ones that are not a
typed error carry no class to match; the same report is what this port can match."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

;;; ---------------------------------------------------------------------------
;;; Warning sinks
;;; ---------------------------------------------------------------------------

(defvar *warnings* '()
  "Warnings the current test's sink received, newest first.")

(defun %message-text (message)
  "MESSAGE's arguments rendered, which is what the logger would print."
  (apply #'format nil (host:message-args message)))

(defun capture-logger-warnings (ctx)
  "Route CTX's WARN-and-error log records into the observation list.

The host logger service owns one sink, and a child context shares it, so
replacing the sink here observes what any service logging through CTX reports."
  (setf *warnings* '())
  (setf (host:logger-service-sink (host:context-logger-service ctx))
        (lambda (message)
          (when (member (host:message-level message)
                        (list host:+log-error+ host:+log-warn+))
            (push (%message-text message) *warnings*)))))

(defun warned-about-p (needle)
  "Whether the current test's sink saw a warning holding NEEDLE."
  (some (lambda (message) (search needle message)) *warnings*))

;;; ---------------------------------------------------------------------------
;;; The registry
;;; ---------------------------------------------------------------------------

(defun boot ()
  "Mount the projection registry and the native agent registry, answering (VALUES CTX FIBER).

The agent registry takes the projection registry as a constructor argument,
because it owns the `turnBoundary' unit, and the helper mounts it through the
native host under the consumer-visible key."
  (let ((ctx (host:make-context)))
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (multiple-value-bind (service fiber)
        (eikonal.harness.test-support.agent-testkit:mount-native-agent ctx)
      (declare (ignore service))
      (values ctx fiber))))

(defun booted ()
  "Load the registry and answer CTX, requiring the service.

A load that failed signals here rather than answering NIL."
  (multiple-value-bind (ctx fiber) (boot)
    (declare (ignore fiber))
    (agents ctx)
    ctx))

(defun agents (ctx)
  "The registry mounted on CTX."
  (host:context-get ctx +agents-service-name+))

(defun dispose-context (ctx)
  "Unload CTX's whole tree, which is what `await ctx.fiber.dispose()' does."
  (host:fiber-dispose (host:context-fiber ctx)))

;;; ---------------------------------------------------------------------------
;;; Agents and factories
;;; ---------------------------------------------------------------------------

(defclass stub-agent (agent)
  ((inbox :initform nil)
   (ctx :initform nil))
  (:documentation
   "A live agent with the two members the registry reads, plus the rest as defaults.

The original's `stubAgent' object literal; a class is what an interface is here,
so the stub is a subclass with everything but identity defaulted."))

(defun stub-agent (id &optional session)
  "One live agent named ID over SESSION, or over a fresh session named ID."
  (make-instance 'stub-agent :id id :session (or session (session-create id))))

(defclass stub-factory (agent-factory)
  ((calls :initform '() :accessor stub-factory-calls))
  (:documentation
   "A factory that records how it was called and answers a fresh agent."))

(defun stub-factory ()
  "One fresh recording factory."
  (make-instance 'stub-factory))

(defmethod agent-factory-create-agent ((factory stub-factory) owner-ctx options)
  (push (list :owner-ctx owner-ctx :options options) (stub-factory-calls factory))
  (list :agent (stub-agent (getf options :session-id))
        :dispose (lambda () nil)))

(defmethod agent-factory-resume ((factory stub-factory) owner-ctx options)
  (push (list :owner-ctx owner-ctx :options options) (stub-factory-calls factory))
  (list :agent (stub-agent (getf options :resume-session-id))
        :dispose (lambda () nil)))

(defun factory-calls (factory)
  "FACTORY's recorded calls, oldest first."
  (reverse (stub-factory-calls factory)))

;;; ---------------------------------------------------------------------------
;;; Session events
;;; ---------------------------------------------------------------------------

(defun message (text)
  "One identified user message holding TEXT."
  (encode-message
   (create-user-message (vector (list :type :text :text text)) (list :kind :user))))

(defun accept (session text)
  "Log an accepted message the way INBOX-APPEND does."
  (session-append session :agent/inbox/spliced
                  (list :target :next-turn :start 0
                        :inserted (vector (message text)))))

(defun claim (session)
  "Log the step-boundary read of one pending message."
  (session-append session :agent/inbox/spliced
                  (list :target :next-turn :start 0 :removed-count 1
                        :inserted (vector))))

(defun cancel-pending (session)
  "Log a cancellation of one pending message, as INBOX-CLEAR does."
  (session-append session :agent/inbox/spliced
                  (list :target :next-turn :start 0 :removed-count 1
                        :inserted (vector) :outcome :canceled)))

(defun stepped-turn (session turn reason)
  "Run one whole turn that reached a model step."
  (session-append session :turn/start (list :turn turn))
  (claim session)
  (session-append session :step/start (list :turn turn :step 1))
  (session-append session :step/end (list :turn turn :step 1))
  (session-append session :turn/end (list :turn turn :reason reason)))

(defun turn-ends (session)
  "SESSION's `turn/end' events, in log order."
  (remove-if-not (lambda (event) (eq :turn/end (event-type event)))
                 (coerce (session-events session 0 nil :decode nil) 'list)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests agent-suite "Harness agent Common Lisp port")
