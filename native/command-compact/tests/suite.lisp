;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; One fixture carries this file: `HARNESS' mounts the command registry, one
;;;; stub compaction engine over a canned result, and the `/compact' plugin, then
;;;; builds one live agent over a detached session — which is what the original's
;;;; `harness' assembles.  The stub engine is the original's `StubCompactionEngine'
;;;; one for one: it records the (agent, signal) pair every call carries, can be
;;;; made to fail or to answer a custom operation, and appends the three log-only
;;;; events a real manual compaction leaves behind.

(in-package #:eikonal.harness.native.command-compact/tests)

(def-suite command-compact-suite
  :description "The human-facing /compact command: registration and disposal, the lifecycle pair, the accounting, and the failure mapping.")

(in-suite command-compact-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled a condition naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin)
  "Load PLUGIN under CTX, re-signalling a failed load, and answer its fiber."
  (let ((fiber (context-plugin ctx plugin)))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun runtime-of (ctx)
  "The command registry mounted on CTX."
  (context-get ctx +commands-service-name+))

;;; ---------------------------------------------------------------------------
;;; The stub engine
;;; ---------------------------------------------------------------------------

(defparameter +result+
  (list :compaction-id (compaction-id "command-compact-test")
        :start-seq 1
        :summary-seq 2
        :end-seq 3
        :summary (vector (list :type :text :text "summary"))
        :shadowed-range (list :start 1 :end 7)
        :shadowed-seqs (vector 1 3 7)
        :shadowed-token-count 42)
  "The canned successful result the stub engine answers.

Its shadowed seqs number three and its shadowed token count is 42, which is what
the accounting text renders.")

(defclass stub-compaction-engine (compaction-engine)
  ((result :initarg :result :initform nil :accessor stub-result)
   (failure :initarg :failure :initform nil :accessor stub-failure)
   (operation :initarg :operation :initform nil :accessor stub-operation)
   (calls :initform '() :accessor stub-calls))
  (:documentation
   "A compaction engine over one canned result.

RESULT is the result a plain call answers, or NIL for a no-op; FAILURE is a
condition every call signals instead, when present; OPERATION is a function of no
arguments that replaces the plain path, for the cases that need to run code
between the call and its answer.  CALLS records every (agent, signal) pair, in
call order, which is what proves the exact target and signal were forwarded."))

(defmethod compaction-engine-compact-if-needed ((engine stub-compaction-engine)
                                               agent trigger signal)
  (declare (ignore engine agent trigger signal))
  nil)

(defmethod compaction-engine-compact-region ((engine stub-compaction-engine)
                                             start end agent &optional signal)
  (declare (ignore engine start end agent signal))
  +result+)

(defmethod compaction-engine-compact-now ((engine stub-compaction-engine)
                                          agent signal &optional source-command-id)
  "Record the call, then answer the configured outcome."
  (push (list :agent agent :signal signal) (stub-calls engine))
  (when (stub-operation engine)
    (return-from compaction-engine-compact-now (funcall (stub-operation engine))))
  (when (stub-failure engine)
    (error (stub-failure engine)))
  (let ((result (stub-result engine)))
    (if (null result)
        nil
        (append-result agent result source-command-id))))

(defun append-result (agent result source-command-id)
  "Append RESULT's three log-only events to AGENT's session and answer RESULT.

The operation identity is shared by all three events, and the initiating command
is named on each of them exactly when one was given."
  (let* ((session (agent-session agent))
         (ids (if source-command-id
                  (list :compaction-id (compaction-result-compaction-id result)
                        :source-command-id source-command-id)
                  (list :compaction-id (compaction-result-compaction-id result)))))
    (session-append session :compaction/start (append ids (list :turn 'null)))
    (session-append session :compaction/summary
                    (append ids
                            (list :summary (compaction-result-summary result)
                                  :shadowed-range (compaction-result-shadowed-range result)
                                  :shadowed-seqs (compaction-result-shadowed-seqs result)
                                  :shadowed-token-count
                                  (compaction-result-shadowed-token-count result)
                                  :provider "command-test"
                                  :model "command-test")))
    (session-append session :compaction/end (append ids (list :turn 'null)))
    (append result ids)))

;;; ---------------------------------------------------------------------------
;;; The harness
;;; ---------------------------------------------------------------------------

(defvar *session-counter* 0
  "Makes every session id this run mints distinct.")


(defun mount-command-compact (ctx engine)
  "Mount the native /compact service over CTX and ENGINE."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (make-command-compact-service
                :context ctx
                :runtime (cordis:context-get ctx +commands-service-name+)
                :compaction engine))
         :provide nil)))

(defun harness (&key (result +result+) failure operation)
  "Mount the composition, plug the command, and answer a fixture list.

RESULT is the stub engine's canned answer; FAILURE a condition it signals
instead; OPERATION a function replacing its plain path.  The agent is built over a
detached session, because the command executor logs its lifecycle pair there and
the original's harness creates a detached session too."
  (let* ((ctx (make-context))
         (_ (eikonal.harness.test-support.commands-testkit:mount-native-commands ctx))
         (engine (make-instance 'stub-compaction-engine
                                :ctx ctx :result result :failure failure
                                :operation operation))
         (fiber (mount-command-compact ctx engine))
         (session (session-create (format nil "command-compact-~d" (incf *session-counter*))))
         (agent (make-instance 'agent :id (session-id session) :session session
                                      :inbox nil :ctx ctx)))
    (declare (ignore _))
    (list :ctx ctx :compact engine :agent agent :session session :plugin fiber)))

;;; ---------------------------------------------------------------------------
;;; Execution
;;; ---------------------------------------------------------------------------

(defun execute (test &optional (suffix "") (signal (make-abort-signal)))
  "Execute `/compact' with SUFFIX through the registry boundary, answering NIL or
the `(:COMMAND-ID … :RESULT …)' execution.

The signal defaults to a fresh, open one, which is what a UI adapter dispatches
with."
  (command-runtime-execute (runtime-of (getf test :ctx))
                           (getf test :agent)
                           (format nil "/compact~a" suffix)
                           (vector)
                           signal))

;;; ---------------------------------------------------------------------------
;;; The lifecycle pair
;;; ---------------------------------------------------------------------------

(defun lifecycle-pair (session)
  "The last `command/run' and `command/done' in SESSION's log, as a two-element list."
  (last (remove-if-not (lambda (event)
                         (member (event-type event) '(:command/run :command/done)))
                       (coerce (session-events session 0 nil :decode nil) 'list))
        2))

(defun expect-last-lifecycle (test args outcome)
  "Assert the executor-owned lifecycle pair and the empty model history.

ARGS is the recorded argument text and OUTCOME the result the pair must state.
Answers the run's command id, which pairs the two events."
  (let* ((session (getf test :session))
         (pair (lifecycle-pair session))
         (run-event (first pair))
         (done-event (second pair)))
    (is (eq :command/run (event-type run-event)))
    (is (eq :command/done (event-type done-event)))
    (let ((command-id (getf (event-data run-event) :command-id)))
      (is (deep-equal-json
           (list :command-id command-id :name "compact" :args args
                 :source (list :kind :user))
           (event-data run-event)))
      (is (deep-equal-json
           (append (list :command-id command-id :kind (getf outcome :kind))
                   (when (member :text outcome) (list :text (getf outcome :text)))
                   (when (and (eq (getf outcome :kind) :success)
                              (member :source-event-seq outcome))
                     (list :source-event-seq (getf outcome :source-event-seq))))
           (event-data done-event)))
      (is (equal command-id (getf (event-data done-event) :command-id)))
      ;; The command is not model history: no surface node and no derived message.
      (is (equalp (vector) (surface-manager-nodes (session-surface session))))
      (is (equalp (vector) (session-derive-messages session)))
      command-id)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests command-compact-suite "Harness /compact command Common Lisp port")
