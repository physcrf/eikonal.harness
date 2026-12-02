;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; One fixture carries this file: `HARNESS' mounts the composition every case
;;;; drives — the session store, the projection registry, the command registry,
;;;; the agent registry, and the goal service — then plugs the `/goal' command
;;;; and registers one live idle agent over a store-published session, which is
;;;; what the original's `harness' does.  An `exploding' agent stands in for the
;;;; original's `vi.spyOn(goals, "get")' a non-goal failure escapes through, and
;;;;  an attachment-store double stands in for the original's object literal so
;;;; the executor's own admission runs against real limits.

(in-package #:eikonal.harness.native.command-goal/tests)

(def-suite command-goal-suite
  :description "The human-facing /goal command: registration, grammar, state transitions, and attachment hand-off.")

(in-suite command-goal-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same JSON data, entry order disregarded."
  (deep-equal-json a b))

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun field (object name)
  "NAME's value in the string-keyed wire OBJECT, or NIL when absent."
  (json-object-field object name))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load, and answer its fiber."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))


(defun mount-command-goal (ctx)
  "Mount the /goal command as the native service the tree mounts."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services
         (list (eikonal.harness.native.command-goal:make-command-goal-service
                :context ctx
                :runtime (cordis:context-get ctx +commands-service-name+)))
         :provide nil)))

(defun store-of (ctx)
  "The session store mounted on CTX."
  (context-get ctx +sessions-service-name+))

(defun registry-of (ctx)
  "The projection registry mounted on CTX."
  (context-get ctx +session-projections-service-name+))

(defun agents-of (ctx)
  "The agent registry mounted on CTX."
  (context-get ctx +agents-service-name+))

(defun runtime-of (ctx)
  "The command registry mounted on CTX."
  (context-get ctx +commands-service-name+))

(defun goals-of (ctx)
  "The goal service CTX provides."
  (context-get ctx +goal-service-name+))

;;; ---------------------------------------------------------------------------
;;; Sessions and stub agents
;;; ---------------------------------------------------------------------------

(defvar *session-counter* 0
  "Makes every session id this run mints distinct.")

(defun mint (prefix)
  "A fresh session id beginning with PREFIX."
  (format nil "~a-~d" prefix (incf *session-counter*)))

(defclass stub-agent (agent)
  ((followups :initform '() :accessor stub-agent-followups))
  (:documentation
   "A live agent over one session whose follow-ups are recorded.

The original's stub object literal defines `followup' to a no-op the attachment
cases replace with a spy; this is the class method that records the messages a
case then inspects."))

(defmethod agent-followup ((subject stub-agent) message)
  "Record MESSAGE as the agent's most recent follow-up."
  (push message (stub-agent-followups subject)))

(defclass exploding-agent (stub-agent)
  ()
  (:documentation
   "A live agent whose identity read fails, standing in for a mocked `goals.get'.

The original makes `ctx.goals.get' throw a bare `Error'; here the goal service's
live-agent check reads AGENT-ID first, so an identity read that signals is the
same unexpected, non-goal failure reaching the executor."))

(defmethod agent-id ((subject exploding-agent))
  "Signal the unexpected failure the original's mock throws."
  (declare (ignore subject))
  (error "unexpected failure"))

(defun harness ()
  "Mount the composition, plug the command, and answer a (:CTX :AGENT :SESSION :PLUGIN) list.

The session is store-created, because the command executor durably logs its
lifecycle pair on it and the goal service observes the store's `session/event'
publication; a detached session would reach neither."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (eikonal.harness.test-support.commands-testkit:mount-native-commands ctx)
    (plug ctx 'agent-registry)
    (eikonal.harness.test-support.goal-testkit:mount-native-goal ctx)
    (let* ((fiber (mount-command-goal ctx))
           (session (session-store-create (store-of ctx) ctx (mint "command-goal")))
           (agent (make-instance 'stub-agent
                                 :id (session-id session)
                                 :session session
                                 :inbox (make-instance 'inbox)
                                 :ctx ctx)))
      (agent-registry-register (agents-of ctx) ctx agent)
      (list :ctx ctx :agent agent :session session :plugin fiber))))

(defun exploding (test)
  "An unregistered agent over TEST's session whose identity read fails."
  (make-instance 'exploding-agent
                 :id "exploding"
                 :session (getf test :session)
                 :inbox (make-instance 'inbox)
                 :ctx (getf test :ctx)))

(defun goal-of (test)
  "TEST's current goal, or NIL when none is current."
  (goal-service-get (goals-of (getf test :ctx)) (getf test :agent)))

(defun ref-of (goal)
  "GOAL's exact compare-and-set ref, as a case would build it."
  (list :id (getf goal :id) :revision (getf goal :revision)))

;;; ---------------------------------------------------------------------------
;;; Execution
;;; ---------------------------------------------------------------------------

(defun execute-line (test agent line &optional (attachments (vector)))
  "Execute LINE on AGENT through the registry boundary, answering the execution."
  (command-runtime-execute (runtime-of (getf test :ctx)) agent line
                           attachments (make-abort-signal)))

(defun result-of (execution)
  "EXECUTION's result, or a loud failure when the command was not registered."
  (if (null execution)
      (error "goal command was not registered")
      (getf execution :result)))

(defun run (test &optional (suffix ""))
  "Execute `/goal' with SUFFIX through the same registry boundary as a UI adapter."
  (result-of (execute-line test (getf test :agent) (format nil "/goal~a" suffix))))

(defun run-with-agent (test agent)
  "Execute a bare `/goal' on AGENT, for the cases that pass a substitute agent."
  (result-of (execute-line test agent "/goal")))

(defun run-with-attachments (test suffix &optional (include-file t))
  "Execute `/goal' with SUFFIX and a mixed composer batch."
  (result-of (execute-line test (getf test :agent)
                           (format nil "/goal~a" suffix)
                           (compose-submitted (png-image "ref.png") include-file))))

(defun domain-events (session)
  "SESSION's events with the executor-owned command lifecycle stripped.

The goal assertions target domain events, so `command/run' and `command/done' are
the bookkeeping this removes.  The original also strips the zero-step turn the
executor wraps a lifecycle event in; this port's executor opens no turn."
  (remove-if (lambda (event)
               (member (event-type event) '(:command/run :command/done) :test #'eq))
             (coerce (session-events session 0 nil :decode nil) 'list)))

(defun domain-event-types (session)
  "The types of SESSION's domain events, in log order."
  (map 'list #'event-type (domain-events session)))

;;; ---------------------------------------------------------------------------
;;; Attachment store double
;;; ---------------------------------------------------------------------------

(defclass test-store (attachment-store)
  ((saved :initform 0 :accessor test-store-saved))
  (:documentation
   "An attachment store whose image writes are counted.

The original's `provideStore' wires an object literal against
`AttachmentStore.prototype'; this is a real subclass, so the base batch gate is
genuinely reused, and COMPOSED-STORE mounts it through the compat adapter under the
seam's own key."))

(defmethod attachment-store-image-limits ((store test-store))
  (declare (ignore store))
  (list :max-image-bytes 1024
        :max-images-per-message 4
        :max-message-image-bytes 1024
        :max-image-pixels 1000000
        :max-image-dimension 2000
        :media-types (vector "image/png")))

(defmethod attachment-store-validate-image ((store test-store) input)
  (declare (ignore store input))
  nil)

(defmethod attachment-store-save-image ((store test-store) input)
  (incf (test-store-saved store))
  (append (list :attachment-id (format nil "att-~a" (test-store-saved store))
                :media-type (save-image-attachment-media-type input)
                :bytes 3 :width 1 :height 1)
          (when (save-image-attachment-name input)
            (list :name (save-image-attachment-name input)))))

(defun composed-store (ctx)
  "Compose a fresh double as CTX's attachment store and answer it.

The double is mounted through the compat adapter and provided under the seam's own
key, the two steps a deployment row performs; a native service is not a Cordis
service, so constructing it registers nothing by itself."
  (let ((store (make-instance 'test-store :name :test-store)))
    (plug ctx 'eikonal.harness.native.compat:native-context-plugin
          (list :services (list store)
                :provide (list (cons :test-store +attachments-service-name+))))
    store))

(defun provide-store (test)
  "Wire the fake store and the same-session file-receipt resolver the executor admits through."
  (composed-store (getf test :ctx))
  (command-runtime-register-file-receipt-resolver
   (runtime-of (getf test :ctx))
   (lambda (receiving-agent receipt-id)
     (declare (ignore receiving-agent))
     (when (equal receipt-id "receipt-notes")
       (list :attachment-id "file-notes" :bytes 5 :name "notes.txt")))))

(defun png-image (&optional name)
  "One submitted image attachment, the original's `{ type: 'image', ... }'."
  (append (list :type :image :media-type "image/png" :data "AAAA")
          (when name (list :name name))))

(defun file-attachment (receipt-id)
  "One submitted file attachment, the original's `{ type: 'file', receiptId }'."
  (list :type :file :receipt-id receipt-id))

(defun compose-submitted (image include-file)
  "The composer batch the attachment cases submit, optionally with the file."
  (if include-file
      (vector image (file-attachment "receipt-notes"))
      (vector image)))

(defun block-types (blocks)
  "Every BLOCK's type, in order."
  (map 'list (lambda (block) (getf block :type)) blocks))

(defun block-name (block)
  "BLOCK's attachment display name, or NIL when it carries none."
  (getf (getf block :attachment) :name))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (fiveam:run 'command-goal-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness human-facing /goal command Common Lisp port~%" passed)
    (unless passed
      (error "The harness human-facing /goal command test suite failed."))
    passed))
