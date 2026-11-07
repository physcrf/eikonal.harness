;;;; commands.lisp --- the parser, the registry, and command execution
;;;;
;;;; Port of the `parseCommand()' and `CommandRuntime' describes of
;;;; tests/commands.spec.ts.  The `command attachments' describe is in
;;;; ATTACHMENTS.LISP.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The promise-shaped cases are rewritten or dropped
;;;;     There is no event loop here: the handler contract is a synchronous
;;;;     CommandResult plist, so a promise cannot outlive the call.
;;;;     `propagates an asynchronously rejected handler' has no counterpart and is
;;;;     dropped; `logs command/done kind error when the signal aborts a hanging
;;;;     handler' likewise, because a synchronous handler never hangs.  `stops
;;;;     awaiting an aborted handler' is rewritten below as three already-aborted
;;;;     signals, which is the part of it the synchronous contract can express.
;;;;   A malformed `-0' result is not covered
;;;;     The original rejects a `-0' sourceEventSeq; no Common Lisp integer
;;;;     distinguishes it from `0', so that case has no counterpart.
;;;;   The `undefined', `null', and `{}' spellings are each one Common Lisp value
;;;;     The original's outputs are three distinct JavaScript values; here
;;;;     `undefined' and `null' are both NIL and `{}' is a plist with no `:kind',
;;;;     so one case covers each shape rather than one per spelling.
;;;;   The `frozen' assertions have no counterpart
;;;;     A Common Lisp vector or plist cannot be frozen; `deepFreeze' is the
;;;;     identity, so every `Object.isFrozen' assertion is dropped.
;;;;   The rejected-listener containment has no arm
;;;;     The original warns for a `commands/change' observer that returns a
;;;;     rejected promise as well as one that throws.  A Common Lisp listener
;;;;     returns a value with no rejection channel, so only the throw arm is
;;;;     exercised; its warning also drops the JavaScript `Error: ' prefix the
;;;;     original's String coercion adds.

(in-package #:eikonal.harness.interaction.commands/tests)

(in-suite commands-suite)

;;; ---------------------------------------------------------------------------
;;; parseCommand()
;;; ---------------------------------------------------------------------------

(test parses-a-command-without-normalizing-trailing-input
  (is (equal (list :name "goal" :raw-input "") (parse-command "/goal")))
  (is (equal (list :name "goal" :raw-input " create the thing")
             (parse-command "/goal create the thing")))
  (is (equal (list :name "goal" :raw-input (format nil "~%create the thing"))
             (parse-command (format nil "/goal~%create the thing"))))
  (is (equal (list :name "goal_name-2" :raw-input (format nil "~c x " #\Tab))
             (parse-command (format nil "/goal_name-2~c x " #\Tab)))))

(test rejects-a-non-command-boundary
  (dolist (line '("goal" " /goal" "/" "/Goal" "/goal/path"))
    (is (null (parse-command line))))
  ;; A trailing non-ASCII character is not the boundary the lookahead accepts.
  (is (null (parse-command (format nil "/goal~c" (code-char #x1F525))))))

;;; ---------------------------------------------------------------------------
;;; CommandRuntime: listing and scoping
;;; ---------------------------------------------------------------------------

(test lists-immutable-global-descriptors-with-input-metadata
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a")))
    (register-command runtime ctx
                      (list "definitionId" "example/inspect"
                            "name" "inspect"
                            "description" "Inspect state"
                            "input" (list "hint" "<target>")
                            "handler" (lambda (invocation)
                                        (declare (ignore invocation))
                                        (list :kind :success))))
    ;; EQUAL compares the elements of two arrays with EQL, so two string-keyed
    ;; descriptors inside distinct vectors never compare equal; the listing is
    ;; read as a list, where EQUAL does descend.
    (is (equal (list (list "definitionId" "example/inspect"
                           "name" "inspect"
                           "description" "Inspect state"
                           "input" (list "hint" "<target>")))
               (coerce (command-runtime-list runtime agent) 'list)))
    (let ((definition (command-runtime-find runtime agent "inspect")))
      (is (equal "inspect" (wire-field definition "name")))
      (is (equal "example/inspect" (wire-field definition "definitionId")))
      (is (functionp (wire-field definition "handler"))))
    (is (null (command-runtime-find runtime agent "missing")))))

(test sorts-distinct-effective-command-names
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a")))
    (register-command runtime ctx (command "zeta"))
    (register-command runtime ctx (command "alpha"))
    (register-command runtime ctx (command "middle"))
    (is (equal '("alpha" "middle" "zeta")
               (names (command-runtime-list runtime agent))))))

(test uses-agent-scoped-shadows-and-removes-them-with-their-scope
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx)))
    (multiple-value-bind (agent scoped scope) (mint-agent-scope ctx "a")
      (let ((other (bare-agent "other")))
        (register-command runtime ctx
                          (list "definitionId" "example/shared"
                                "name" "shared"
                                "description" "command shared"
                                "handler" (lambda (invocation)
                                            (declare (ignore invocation))
                                            (list :kind :success :text "global"))))
        (register-command runtime scoped (command "shared" "scoped"))
        (is (equal '("shared") (names (command-runtime-list runtime agent))))
        (is (functionp (wire-field (command-runtime-find runtime agent "shared") "handler")))
        (is (not (key-present-p (aref (command-runtime-list runtime agent) 0)
                                "definitionId")))
        (is (equal '("shared") (names (command-runtime-list runtime other))))
        (is (equal (list :kind :success :text "scoped")
                   (getf (command-runtime-execute runtime agent "/shared" (vector)
                                                  (make-abort-signal))
                         :result)))
        (scope-dispose scope)
        (is (equal "example/shared"
                   (wire-field (aref (command-runtime-list runtime agent) 0) "definitionId")))
        (is (equal "global"
                   (getf (getf (command-runtime-execute runtime agent "/shared" (vector)
                                                        (make-abort-signal))
                               :result)
                         :text)))))))

(test removes-a-registration-when-its-contributing-plugin-fiber-is-disposed
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a")))
    (let ((fiber (context-plugin ctx
                                 (lambda (inner config)
                                   (declare (ignore config))
                                   (register-command runtime inner (command "temporary"))))))
      (is (functionp (wire-field (command-runtime-find runtime agent "temporary") "handler")))
      (fiber-dispose fiber)
      (is (null (command-runtime-find runtime agent "temporary"))))))

(test rejects-duplicates-within-one-layer-while-allowing-a-scoped-shadow
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx)))
    (multiple-value-bind (agent scoped) (mint-agent-scope ctx "a")
      (declare (ignore agent))
      (register-command runtime ctx (command "same"))
      (is (signalled-with "agent.ctx"
                          (lambda () (register-command runtime ctx (command "same")))))
      (register-command runtime scoped (command "same"))
      (is (signalled-with "already registered in this scope"
                          (lambda () (register-command runtime scoped (command "same"))))))))

(test notifies-on-registration-and-disposal-while-containing-broken-observers
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (changes 0)
         (after-failures 0))
    (context-on ctx 'commands/change (lambda () (incf changes)))
    (let ((dispose (register-command runtime ctx (command "live"))))
      (funcall dispose)
      (funcall dispose)
      (is (eql 2 changes)))
    (capture-logger-warnings ctx)
    (context-on ctx 'commands/change (lambda () (error "observer threw")))
    (context-on ctx 'commands/change (lambda () (incf after-failures)))
    (let ((remove-contained (register-command runtime ctx (command "contained")))
          (agent (mint-agent-scope ctx "a")))
      (is (functionp (wire-field (command-runtime-find runtime agent "contained") "handler")))
      (is (eql 1 after-failures))
      (is (warned-about "commands/change listener threw: observer threw"))
      (funcall remove-contained)
      (is (null (command-runtime-find runtime agent "contained")))
      (is (eql 2 after-failures)))))

;;; ---------------------------------------------------------------------------
;;; CommandRuntime: definition and result boundaries
;;; ---------------------------------------------------------------------------

(test rejects-non-string-descriptions-and-input-hints-with-boundary-diagnostics
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (handler (lambda (invocation)
                    (declare (ignore invocation))
                    (list :kind :success))))
    (is (signalled-with "command \"description-type\" description must be a string"
                        (lambda ()
                          (register-command runtime ctx
                                            (list "name" "description-type"
                                                  "description" nil
                                                  "handler" handler)))))
    (is (signalled-with "command \"hint-type\" input hint must be a string"
                        (lambda ()
                          (register-command runtime ctx
                                            (list "name" "hint-type"
                                                  "description" "command hint-type"
                                                  "input" (list "hint" 42)
                                                  "handler" handler)))))
    (is (signalled-with "command \"input-type\" input hint must be a string"
                        (lambda ()
                          (register-command runtime ctx
                                            (list "name" "input-type"
                                                  "description" "command input-type"
                                                  "input" nil
                                                  "handler" handler)))))))

(test rejects-invalid-definitions
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (handler (lambda (invocation)
                    (declare (ignore invocation))
                    (list :kind :success))))
    (is (signalled-with "command name"
                        (lambda ()
                          (register-command runtime ctx
                                            (list "name" "Bad"
                                                  "description" "command Bad"
                                                  "handler" handler)))))
    (is (signalled-with "description"
                        (lambda ()
                          (register-command runtime ctx
                                            (list "name" "empty-description"
                                                  "description" " "
                                                  "handler" handler)))))
    (is (signalled-with "input hint"
                        (lambda ()
                          (register-command runtime ctx
                                            (list "name" "empty-hint"
                                                  "description" "command empty-hint"
                                                  "input" (list "hint" "")
                                                  "handler" handler)))))
    (is (signalled-with "handler"
                        (lambda ()
                          (register-command runtime ctx
                                            (list "name" "bad-handler"
                                                  "description" "command bad-handler"
                                                  "handler" nil)))))))

(test passes-exact-invocation-context-and-detaches-valid-handler-results
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (seen nil)
         (signal (make-abort-signal)))
    (register-command runtime ctx
                      (list "name" "run"
                            "description" "Run it"
                            "handler" (lambda (invocation)
                                        (setf seen invocation)
                                        (list :kind :success :text "ok"))))
    (let ((execution (command-runtime-execute runtime agent "/run  untouched "
                                              (vector) signal)))
      (is (equal (list :kind :success :text "ok") (getf execution :result)))
      (is (stringp (getf execution :command-id)))
      (is (eq agent (getf seen :agent)))
      (is (equal "  untouched " (getf seen :raw-input)))
      (is (eq signal (getf seen :signal))))
    (is (null (command-runtime-execute runtime agent "run" (vector) signal)))
    (is (null (command-runtime-execute runtime agent "/missing" (vector) signal)))))

(test rejects-malformed-handler-results
  (dolist (case (list
                 (list :result nil :fragment "CommandResult")
                 (list :result (list :note "nope") :fragment "CommandResult")
                 (list :result (list :kind :success :text 1) :fragment "success text")
                 (list :result (list :kind :success :source-event-seq -1)
                       :fragment "sourceEventSeq")
                 (list :result (list :kind :success :source-event-seq 1.5)
                       :fragment "sourceEventSeq")
                 (list :result (list :kind :success :source-event-seq "1")
                       :fragment "sourceEventSeq")
                 (list :result (list :kind :error :text "") :fragment "error text")
                 (list :result (list :kind :error :text 1) :fragment "error text")
                 (list :result (list :kind :future :text "x")
                       :fragment "unknown result kind")))
    (let* ((ctx (mounted))
           (runtime (runtime-of ctx))
           (agent (mint-agent-scope ctx "a"))
           (output (getf case :result)))
      (register-command runtime ctx
                        (list "name" "broken"
                              "description" "Broken"
                              "handler" (lambda (invocation)
                                          (declare (ignore invocation))
                                          output)))
      (is (signalled-with (getf case :fragment)
                          (lambda ()
                            (command-runtime-execute runtime agent "/broken" (vector)
                                                     (make-abort-signal))))))))

;;; ---------------------------------------------------------------------------
;;; CommandRuntime: execution and the lifecycle pair
;;; ---------------------------------------------------------------------------

(test returns-a-detached-expected-error-result
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a")))
    (register-command runtime ctx
                      (list "name" "denied"
                            "description" "Denied"
                            "handler" (lambda (invocation)
                                        (declare (ignore invocation))
                                        (list :kind :error :text "not now"))))
    (is (equal (list :kind :error :text "not now")
               (getf (command-runtime-execute runtime agent "/denied" (vector)
                                              (make-abort-signal))
                     :result)))
    (register-command runtime ctx
                      (list "name" "silent"
                            "description" "No output"
                            "handler" (lambda (invocation)
                                        (declare (ignore invocation))
                                        (list :kind :success))))
    (is (equal (list :kind :success)
               (getf (command-runtime-execute runtime agent "/silent" (vector)
                                              (make-abort-signal))
                     :result)))))

(test an-already-aborted-signal-settles-as-its-reason-before-the-handler
  ;; Rewrites the original's `stops awaiting an aborted handler'.  The original's
  ;; first case aborts a pending promise from outside; a synchronous handler
  ;; cannot outlive its call, so the three abort-reason shapes are checked as
  ;; already-aborted signals instead, and no lifecycle pair is logged because the
  ;; abort precedes the run append.
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (calls 0))
    (register-command runtime ctx
                      (list "name" "wait"
                            "description" "Wait"
                            "handler" (lambda (invocation)
                                        (declare (ignore invocation))
                                        (incf calls)
                                        (list :kind :success))))
    (let ((signal (make-abort-signal)))
      (abort-signal-abort signal "operator cancelled command")
      (is (signalled-with "operator cancelled command"
                          (lambda ()
                            (command-runtime-execute runtime agent "/wait" (vector)
                                                     signal)))))
    (let ((signal (make-abort-signal)))
      (abort-signal-abort signal (make-condition 'simple-error
                                                 :format-control "already gone"
                                                 :format-arguments nil))
      (is (signalled-with "already gone"
                          (lambda ()
                            (command-runtime-execute runtime agent "/wait" (vector)
                                                     signal)))))
    (let ((signal (make-abort-signal)))
      (abort-signal-abort signal (list :source "test"))
      (is (signalled-with "command aborted"
                          (lambda ()
                            (command-runtime-execute runtime agent "/wait" (vector)
                                                     signal)))))
    (is (eql 0 calls))
    (is (null (event-types (agent-session agent))))))

(test observes-an-abort-triggered-synchronously-inside-the-handler
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (signal (make-abort-signal)))
    (register-command runtime ctx
                      (list "name" "self-abort"
                            "description" "Abort before returning"
                            "handler" (lambda (invocation)
                                        (declare (ignore invocation))
                                        (abort-signal-abort signal "aborted in handler")
                                        (list :kind :success))))
    (is (signalled-with "aborted in handler"
                        (lambda ()
                          (command-runtime-execute runtime agent "/self-abort" (vector)
                                                   signal))))
    (is (equal '(:command/run :command/done) (event-types (agent-session agent))))
    (let ((done (getf (second (lifecycle-of agent)) :data)))
      (is (eq :error (getf done :kind)))
      (is (equal "aborted in handler" (getf done :text))))))

(test logs-a-paired-run-and-done-around-a-successful-handler
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a")))
    (register-command runtime ctx (command "deploy" "deployed"))
    (let* ((execution (command-runtime-execute runtime agent "/deploy now" (vector)
                                               (make-abort-signal)))
           (lifecycle (lifecycle-of agent))
           (run (getf (first lifecycle) :data))
           (done (getf (second lifecycle) :data)))
      (is (equal '(:command/run :command/done)
                 (mapcar (lambda (entry) (getf entry :type)) lifecycle)))
      (is (equal "deploy" (getf run :name)))
      (is (equal " now" (getf run :args)))
      (is (equal (list :kind :user) (getf run :source)))
      (is (eq :success (getf done :kind)))
      (is (equal "deployed" (getf done :text)))
      (is (equal (getf run :command-id) (getf done :command-id)))
      (is (equal (getf execution :command-id) (getf run :command-id)))
      ;; Direct log-only appends: no turn is opened for the pair on an idle log.
      (is (equal '(:command/run :command/done) (event-types (agent-session agent)))))))

(test preserves-an-earlier-domain-event-reference-on-successful-settlement
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (session (agent-session agent))
         (source (session-append session :turn/start (list :turn 1))))
    (register-command runtime ctx
                      (list "name" "linked"
                            "description" "Link outcome"
                            "handler" (lambda (invocation)
                                        (declare (ignore invocation))
                                        (list :kind :success :text "linked"
                                              :source-event-seq (event-seq source)))))
    (let ((execution (command-runtime-execute runtime agent "/linked" (vector)
                                              (make-abort-signal)))
          (done (getf (second (lifecycle-of agent)) :data)))
      (is (equal (list :kind :success :text "linked"
                       :source-event-seq (event-seq source))
                 (getf execution :result)))
      (is (eq :success (getf done :kind)))
      (is (equal "linked" (getf done :text)))
      (is (eql (event-seq source) (getf done :source-event-seq))))))

(test omits-raw-input-from-command-run-when-a-domain-event-owns-it
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (seen nil))
    (register-command runtime ctx
                      (list "name" "private"
                            "description" "Record privately"
                            "recordInput" nil
                            "handler" (lambda (invocation)
                                        (setf seen invocation)
                                        (list :kind :success))))
    (command-runtime-execute runtime agent "/private keep this once" (vector)
                             (make-abort-signal))
    (is (equal " keep this once" (getf seen :raw-input)))
    (let ((run (getf (first (lifecycle-of agent)) :data)))
      (is (not (key-present-p run :args))))))

(test mints-distinct-monotonic-command-ids-across-executions
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a")))
    (register-command runtime ctx (command "first"))
    (register-command runtime ctx (command "second"))
    (command-runtime-execute runtime agent "/first" (vector) (make-abort-signal))
    (command-runtime-execute runtime agent "/second" (vector) (make-abort-signal))
    (let ((ids (loop for entry in (lifecycle-of agent)
                     when (eq :command/run (getf entry :type))
                       collect (getf (getf entry :data) :command-id))))
      (is (eql 2 (length ids)))
      (is (eql 2 (length (remove-duplicates ids :test #'equal)))))))

(test logs-done-error-for-an-expected-error-result
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a")))
    (register-command runtime ctx
                      (list "name" "denied"
                            "description" "Denied"
                            "handler" (lambda (invocation)
                                        (declare (ignore invocation))
                                        (list :kind :error :text "not now"))))
    (command-runtime-execute runtime agent "/denied" (vector) (make-abort-signal))
    (let* ((lifecycle (lifecycle-of agent))
           (run (getf (first lifecycle) :data))
           (done (getf (second lifecycle) :data)))
      (is (equal "denied" (getf run :name)))
      (is (eq :error (getf done :kind)))
      (is (equal "not now" (getf done :text))))))

(test logs-done-error-when-the-handler-throws-and-preserves-the-throw
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a")))
    (register-command runtime ctx
                      (list "name" "boom"
                            "description" "Throw"
                            "handler" (lambda (invocation)
                                        (declare (ignore invocation))
                                        (error "handler exploded"))))
    (is (signalled-with "handler exploded"
                        (lambda ()
                          (command-runtime-execute runtime agent "/boom" (vector)
                                                   (make-abort-signal)))))
    (let ((done (getf (second (lifecycle-of agent)) :data)))
      (is (eq :error (getf done :kind)))
      (is (equal "handler exploded" (getf done :text))))))

(test logs-nothing-for-admission-misses
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (signal (make-abort-signal)))
    (register-command runtime ctx (command "real"))
    (command-runtime-execute runtime agent "not a command" (vector) signal)
    (command-runtime-execute runtime agent "/missing" (vector) signal)
    (is (null (event-types (agent-session agent))))))

(test joins-an-open-turn-without-synthetic-turns
  (let* ((ctx (mounted))
         (runtime (runtime-of ctx))
         (agent (mint-agent-scope ctx "a"))
         (session (agent-session agent)))
    (register-command runtime ctx (command "mid"))
    (session-append session :turn/start (list :turn 1))
    (command-runtime-execute runtime agent "/mid" (vector) (make-abort-signal))
    (is (equal '(:turn/start :command/run :command/done) (event-types session)))))
