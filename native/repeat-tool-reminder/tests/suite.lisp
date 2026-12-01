;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of `packages/guard/repeat-tool-reminder/tests/repeat-tool-reminder.spec.ts'.
;;;; One fixture mounts the composition every case drives — the loop's
;;;; prerequisite services, the guard, the production loop, and two content tools
;;;; (`probe' and `other') — and each case supplies its own scripted model, so the
;;;; whole guard is exercised through a real agent loop against a written-down
;;;; script and no network.
;;;;
;;;; Differences from the original:
;;;;
;;;;   There is no `await', so `waitForIdle' has no subject
;;;;     A synchronous port has finished a turn before AGENT-FOLLOWUP returns:
;;;;     the wake drives the whole turn inline and the driver contains every
;;;;     failure.  The agent is therefore idle at the next form, and a case reads
;;;;     the session log directly.
;;;;
;;;;   `vi.waitFor' teardown and WeakMap drop-on-disposal are not expressible
;;;;     The original's last chain case disposes the scope owning an agent, which
;;;;     drops its WeakMap entry, and then reuses the session id.  This port keeps
;;;;     every agent it creates reachable through the registry and cannot force a
;;;;     weak-table sweep, so that case's *observable* half — a second agent's
;;;;     chain starting at one — is what `a-fresh-agent-keeps-its-own-chain' below
;;;;     checks.  The weak-table drop itself is a property of the EQ weak table
;;;;     `src/index.lisp' already documents.
;;;;
;;;;   A config refusal is read as the message the mount reports
;;;;     `await expect(ctx.plugin(...)).rejects.toThrow(/…/)' is a failed plugin
;;;;     load here.  The mount records the failure on its fiber and FIBER-AWAIT
;;;;     re-signals it, so each config case catches that condition and asserts the
;;;;     substring its validator wrote.

(in-package #:eikonal.harness.native.repeat-tool-reminder/tests)

(def-suite repeat-tool-reminder-suite
  :description "The advisory repeat-call guard: chain semantics, threshold escalation, canonicalization, folding onto a downstream decision, and fail-loud config validation.")

(in-suite repeat-tool-reminder-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Mount the native guard under CTX, re-signalling a failed load, and answer its fiber.

PLUGIN is ignored: the cases still name the row they mean, while the fixture mounts
the native service through the adapter, exactly as the standard tree does."
  (declare (ignore plugin))
  (let ((fiber (context-plugin
                ctx 'eikonal.harness.native.compat:native-context-plugin
                (list :services
                      (list (make-repeat-tool-reminder
                             :config (or config '())
                             :on (eikonal.harness.native.compat:listener-capability ctx)))
                      :provide nil))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun ok-tool (name)
  "A content tool NAME answering a single `ok' text block."
  (define-content-tool-fixture
    (list :name name
          :description "answers ok"
          :parameters +empty-object+
          :execute (lambda (arguments exec)
                     (declare (ignore arguments exec))
                     (vector (list :type :text :text "ok"))))))

(defun register (ctx definition)
  "Register DEFINITION through CTX's tool registry."
  (tool-runtime-register (context-get ctx +tool-runtime-service-name+) ctx definition))

(defun registry-of (ctx)
  "The tool registry CTX provides."
  (context-get ctx +tool-runtime-service-name+))

(defun harness (&optional config)
  "A fresh context carrying the guard, the production loop, and both tools.

The guard is loaded before the loop, exactly as the original's `harness' does, so
its listeners are in place before any agent runs.  The value is a plist holding
the context and the loop harness a case creates agents through."
  (let* ((ctx (make-context)))
    (mount-agent-loop-test-dependencies ctx)
    (plug ctx 'repeat-tool-reminder config)
    (let ((loop-harness (mount-agent-loop-test-harness ctx)))
      (register ctx (ok-tool "probe"))
      (register ctx (ok-tool "other"))
      (list :ctx ctx :harness loop-harness))))

(defvar *session-counter* 0
  "Makes every session id this run mints distinct.")

(defun mint (prefix)
  "A fresh session id beginning with PREFIX."
  (format nil "~a-~d" prefix (incf *session-counter*)))

(defun create-agent (world script &key (provider "mock") (model "mock") session)
  "Register SCRIPT under PROVIDER and create one agent over a fresh session.

Answers a plist holding the live agent and the adapter, whose request list a case
can inspect.  The adapter is registered before the agent is created, because
creation resolves the route."
  (let ((adapter (make-instance 'scripted-adapter :script script))
        (ctx (getf world :ctx)))
    (llm-register-adapter ctx (list provider) adapter)
    (list :agent (harness.create (getf world :harness) (or session (mint "session"))
                                 (list :provider provider :model model))
          :adapter adapter)))

(defun say (agent text)
  "Submit one user turn holding TEXT and drive it to completion."
  (agent-followup agent (user-text text)))

;;; ---------------------------------------------------------------------------
;;; The scripted model
;;; ---------------------------------------------------------------------------
;; The guard is only reachable through a live loop, so the model is scripted: one
;; entry consumed per call and every call remembered, this port's stand-in for the
;; original's `MockAdapter' from the agent-loop tests.

(defclass scripted-adapter (llm-adapter)
  ((script :initarg :script :accessor scripted-adapter-script)
   (requests :initform '() :accessor scripted-adapter-requests))
  (:documentation
   "An adapter replaying one written-down script, remembering every call it served."))

(defmethod adapter-stream ((adapter scripted-adapter) options &key on-chunk)
  (push options (scripted-adapter-requests adapter))
  (let ((entry (pop (scripted-adapter-script adapter))))
    (unless entry
      (error "ScriptedAdapter: script exhausted"))
    (if (functionp entry) (funcall entry options) entry)))

(defun text-response (text)
  "One successful reply streaming TEXT and finishing on its own."
  (coerce (list (list :type :block-start :index 0 :block-type :text)
                (list :type :text-delta :index 0 :text text)
                (list :type :block-end :index 0
                      :block (list :type :text :text text))
                (list :type :finish :reason (list :kind :stop)))
          'vector))

(defun tool-call-response (call-id name arguments)
  "One scripted reply calling NAME with ARGUMENTS.

The arguments arrive as two deltas, which is what makes the assembler accumulate
them rather than take the `block-end' at face value, and the finish reason is
`tool-calls' rather than `stop'."
  (let* ((text (json-stringify arguments))
         (split (min 5 (length text))))
    (coerce (list (list :type :block-start :index 0 :block-type :tool-call)
                  (list :type :tool-call-delta :index 0 :id call-id :name name
                        :arguments-delta (subseq text 0 split))
                  (list :type :tool-call-delta :index 0 :id call-id :name name
                        :arguments-delta (subseq text split))
                  (list :type :block-end :index 0
                        :block (list :type :tool-call :id call-id :name name
                                     :arguments text))
                  (list :type :finish :reason (list :kind :tool-calls)))
            'vector)))

(defun repeated-probe-script (count arguments &optional (text "done"))
  "COUNT identical `probe' calls with ARGUMENTS, then one text reply."
  (append (loop for index from 0 below count
                collect (tool-call-response (format nil "c~d" index) "probe" arguments))
          (list (text-response text))))

;;; ---------------------------------------------------------------------------
;;; Reading the session log
;;; ---------------------------------------------------------------------------

(defun user-text (text)
  "One user-role message holding TEXT, sourced as the user."
  (create-user-message (vector (list :type :text :text text)) (list :kind :user)))

(defun block-text (block)
  "BLOCK's text when it is a text block, else the empty string."
  (if (eq (getf block :type) :text) (getf block :text) ""))

(defun reminders (agent)
  "Every injected-context user message in AGENT's log, as `(:TEXT :SOURCE)' plists.

A reminder is the only non-user user/message this guard injects; the filter is the
original's `source.kind !== 'user''."
  (loop for event across (session-events (agent-session agent) 0 nil :decode nil)
        when (and (eq (event-type event) :user/message)
                  (not (eq (getf (getf (event-data event) :source) :kind) :user)))
          collect (list :text (format nil "~{~a~^|~}"
                                      (map 'list #'block-text
                                           (getf (event-data event) :content)))
                        :source (getf (event-data event) :source))))

(defun reminder-texts (agent)
  "The joined text of each reminder in AGENT's log, oldest first."
  (mapcar (lambda (reminder) (getf reminder :text)) (reminders agent)))

(defun guard-source (tool count)
  "The notice source the guard stamps on a reminder naming TOOL at COUNT."
  (list :kind :repeat-tool-reminder :form :notice
        :summary (format nil "~a × ~d" tool count)))

(defun tool-result-messages (agent)
  "Every `tool/result' message in AGENT's log, oldest first.

A tool result is a native V4 `:TOOL'-role message: the outcome is the message's
own `:IS-ERROR', and its content blocks are the result itself rather than a
`tool-result' wrapper (see log §7.15)."
  (loop for event across (session-events (agent-session agent) 0 nil :decode nil)
        when (eq (event-type event) :tool/result)
          collect (getf (event-data event) :message)))

(defun tool-result-blocks (agent)
  "Every content block of each `tool/result' message in AGENT's log, oldest first."
  (loop for message in (tool-result-messages agent)
        append (coerce (message-content message) 'list)))

;;; ---------------------------------------------------------------------------
;;; Threshold escalation
;;; ---------------------------------------------------------------------------

(test reminds-gently-at-the-first-default-threshold-and-in-detail-at-the-second
  (let* ((world (harness))
         (run (create-agent world (repeated-probe-script 5 '("q" "same"))))
         (agent (getf run :agent)))
    (say agent "go")
    (is (agent-when-idle agent))
    (let ((found (reminders agent)))
      (is (= 2 (length found)))
      (is (search "repeating the exact same tool call" (getf (first found) :text)))
      (is (equal (guard-source "probe" 3) (getf (first found) :source)))
      (is (search "consecutive_calls: 5" (getf (second found) :text)))
      (is (search "- tool: probe" (getf (second found) :text)))
      (is (search "{\"q\":\"same\"}" (getf (second found) :text)))
      (is (equal (guard-source "probe" 5) (getf (second found) :source))))))

(test keys-the-gentle-text-to-the-first-threshold-not-the-literal-three
  ;; Unsorted on purpose: resolution normalizes ascending, so the gentle tier is 2.
  (let* ((world (harness '(:thresholds #(4 2))))
         (run (create-agent world (repeated-probe-script 4 +empty-object+)))
         (agent (getf run :agent)))
    (say agent "go")
    (let ((found (reminders agent)))
      (is (= 2 (length found)))
      (is (search "repeating the exact same tool call" (getf (first found) :text)))
      (is (search "consecutive_calls: 4" (getf (second found) :text))))))

;;; ---------------------------------------------------------------------------
;;; The chain
;;; ---------------------------------------------------------------------------

(test caps-the-detailed-arguments-at-arguments-preview-chars
  ;; Detection still keys on the full canonical string; only the quoted text is cut.
  (let* ((world (harness '(:thresholds #(2 3) :arguments-preview-chars 24)))
         (payload (make-string 400 :initial-element #\x))
         (run (create-agent world (repeated-probe-script 3 (list "body" payload))))
         (agent (getf run :agent)))
    (say agent "go")
    (let* ((found (reminders agent))
           (detailed (getf (second found) :text))
           (head (concatenate 'string "{\"body\":\""
                              (make-string 15 :initial-element #\x))))
      (is (= 2 (length found)))
      (is (search "- arguments: " detailed))
      (is (search head detailed))
      (is (search "… (+387 more chars)" detailed))
      (is (not (search payload detailed))))))

(test a-different-tracked-call-resets-the-chain
  (let* ((world (harness))
         (run (create-agent world
                            (append (list (tool-call-response "c1" "probe" '("q" 1))
                                          (tool-call-response "c2" "probe" '("q" 1))
                                          (tool-call-response "c3" "other" +empty-object+)
                                          (tool-call-response "c4" "probe" '("q" 1))
                                          (tool-call-response "c5" "probe" '("q" 1))
                                          (tool-call-response "c6" "probe" '("q" 1)))
                                    (list (text-response "done")))))
         (agent (getf run :agent)))
    (say agent "go")
    (is (= 1 (length (reminders agent))))))

(test excluded-calls-are-transparent
  (let* ((world (harness '(:exclude #("other"))))
         (run (create-agent world
                            (append (list (tool-call-response "c1" "probe" '("q" 1))
                                          (tool-call-response "c2" "other" +empty-object+)
                                          (tool-call-response "c3" "probe" '("q" 1))
                                          (tool-call-response "c4" "other" +empty-object+)
                                          (tool-call-response "c5" "probe" '("q" 1)))
                                    (list (text-response "done")))))
         (agent (getf run :agent)))
    (say agent "go")
    (let ((found (reminders agent)))
      (is (= 1 (length found)))
      (is (search "repeating the exact same tool call" (getf (first found) :text))))))

(test include-patterns-track-only-matching-tools
  (let* ((world (harness '(:include #("pro*"))))
         (run (create-agent world
                            (append (list (tool-call-response "c1" "other" +empty-object+)
                                          (tool-call-response "c2" "other" +empty-object+)
                                          (tool-call-response "c3" "other" +empty-object+)
                                          (tool-call-response "c4" "probe" +empty-object+)
                                          (tool-call-response "c5" "probe" +empty-object+)
                                          (tool-call-response "c6" "probe" +empty-object+))
                                    (list (text-response "done")))))
         (agent (getf run :agent)))
    (say agent "go")
    (let ((found (reminders agent)))
      (is (= 1 (length found)))
      (is (search "repeating the exact same tool call" (getf (first found) :text))))))

(test a-pattern-dot-matches-only-a-literal-dot
  ;; `pr.be' would match `probe' as a regular expression; as a wildcard it must not.
  (let* ((world (harness '(:exclude #("pr.be"))))
         (run (create-agent world (repeated-probe-script 3 +empty-object+)))
         (agent (getf run :agent)))
    (say agent "go")
    (is (= 1 (length (reminders agent))))))

(test every-exclude-pattern-is-compiled-not-just-the-last
  ;; LOOP's iteration variable is bound once and stepped with SETQ, so closures
  ;; over it would all read the last pattern: `other' would stop being excluded
  ;; and its three identical calls would raise a reminder.
  (let* ((world (harness '(:exclude #("other" "nothing*"))))
         (run (create-agent world
                            (append (list (tool-call-response "c1" "other" +empty-object+)
                                          (tool-call-response "c2" "other" +empty-object+)
                                          (tool-call-response "c3" "other" +empty-object+))
                                    (list (text-response "done")))))
         (agent (getf run :agent)))
    (say agent "go")
    (is (= 0 (length (reminders agent))))))

(test every-include-pattern-is-compiled-not-just-the-last
  ;; The include half has the same failure shape: with closures sharing LOOP's
  ;; variable only `zzz*' would be tracked, so the three repeated probes would
  ;; raise nothing.
  (let* ((world (harness '(:include #("pro*" "zzz*"))))
         (run (create-agent world (repeated-probe-script 3 +empty-object+)))
         (agent (getf run :agent)))
    (say agent "go")
    (is (= 1 (length (reminders agent))))))

(test canonicalization-ignores-property-order-deeply
  (let* ((world (harness))
         (run (create-agent world
                            (append (list (tool-call-response
                                           "c1" "probe"
                                           (list "a" 1 "nested" (list "x" (vector 1 2) "y" 'null)))
                                          (tool-call-response
                                           "c2" "probe"
                                           (list "nested" (list "y" 'null "x" (vector 1 2)) "a" 1))
                                          (tool-call-response
                                           "c3" "probe"
                                           (list "a" 1 "nested" (list "x" (vector 1 2) "y" 'null))))
                                    (list (text-response "done")))))
         (agent (getf run :agent)))
    (say agent "go")
    ;; All three canonicalize identically, so the third trips the default threshold.
    (is (= 1 (length (reminders agent))))))

(test keys-chains-per-agent
  ;; Two agents in one registry: one repeating must never trip the other.
  (let* ((world (harness))
         (run-a (create-agent world (repeated-probe-script 2 '("q" 1))
                              :provider "mock-a" :model "model-a"))
         (run-b (create-agent world (repeated-probe-script 3 '("q" 1))
                              :provider "mock-b" :model "model-b")))
    (say (getf run-a :agent) "go")
    (say (getf run-b :agent) "go")
    (is (= 0 (length (reminders (getf run-a :agent)))))
    (is (= 1 (length (reminders (getf run-b :agent)))))))

(test a-new-user-prompt-resets-the-chain
  (let* ((world (harness))
         (run (create-agent world
                            (list (tool-call-response "c1" "probe" '("q" 1))
                                  (tool-call-response "c2" "probe" '("q" 1))
                                  (text-response "turn one done")
                                  (tool-call-response "c3" "probe" '("q" 1))
                                  (text-response "turn two done"))))
         (agent (getf run :agent)))
    (say agent "go")
    (say agent "again")
    ;; Without the reset the second turn's call would be the third in a row.
    (is (= 0 (length (reminders agent))))))

(test a-fresh-agent-keeps-its-own-chain
  ;; The port keeps every created agent reachable, so the WeakMap drop cannot be
  ;; forced; this checks the half that is observable — a second agent's chain
  ;; starts at one rather than continuing the first agent's.
  (let* ((world (harness))
         (run-a (create-agent world (repeated-probe-script 1 '("q" 1))
                              :provider "mock-a" :model "model-a"
                              :session "reused-a"))
         (run-b (create-agent world (repeated-probe-script 1 '("q" 1))
                              :provider "mock-b" :model "model-b"
                              :session "reused-b")))
    (say (getf run-a :agent) "go")
    (say (getf run-b :agent) "go")
    (is (= 0 (length (reminders (getf run-b :agent)))))))

(test counts-denied-calls
  ;; A model hammering a denied call is exactly the loop worth breaking, so the
  ;; post-execute waterfall sees denied calls and counts them.
  (let* ((world (harness '(:thresholds #(2))))
         (ctx (getf world :ctx)))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (list :kind :deny :reason "sealed")))
    (let* ((run (create-agent world (repeated-probe-script 2 '("q" 1))))
           (agent (getf run :agent)))
      (say agent "go")
      (is (= 1 (length (reminders agent)))))))

(test ignores-direct-executes-with-no-agent
  (let* ((world (harness '(:thresholds #(2))))
         (ctx (getf world :ctx)))
    (let ((direct (tool-runtime-execute
                   (registry-of ctx)
                   (list :call-id "d1" :name "probe" :arguments '("q" 1)
                         :signal (make-abort-signal)))))
      (is (not (getf direct :is-error))))
    (let* ((run (create-agent world (repeated-probe-script 1 '("q" 1))))
           (agent (getf run :agent)))
      (say agent "go")
      ;; Had the direct call counted, this first agent call would be the second.
      (is (= 0 (length (reminders agent)))))))

;;; ---------------------------------------------------------------------------
;;; Folding onto the downstream decision
;;; ---------------------------------------------------------------------------

(test folds-the-reminder-onto-a-downstream-block-and-keeps-its-feedback
  (let* ((world (harness '(:thresholds #(2))))
         (ctx (getf world :ctx))
         (downstream (create-user-message
                      (vector (list :type :text :text "downstream-ctx"))
                      (list :kind :plugin :plugin "test"))))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result next))
                  (list :kind :block
                        :feedback (vector (list :type :text :text "nope"))
                        :additional-contexts (vector downstream))))
    (let* ((run (create-agent world (repeated-probe-script 2 '("q" 1))))
           (agent (getf run :agent)))
      (say agent "go")
      (let ((found (reminders agent)))
        (is (= 3 (length found)))
        (is (equal "downstream-ctx" (getf (first found) :text)))
        (is (equal (list :kind :plugin :plugin "test") (getf (first found) :source)))
        (is (search "repeating the exact same tool call" (getf (second found) :text)))
        (is (equal (guard-source "probe" 2) (getf (second found) :source)))
        (is (equal "downstream-ctx" (getf (third found) :text))))
      (let ((messages (tool-result-messages agent))
            (blocks (tool-result-blocks agent)))
        (is (every (lambda (message) (getf message :is-error)) messages))
        (is (equal "nope" (getf (second blocks) :text))))))

(test preserves-a-downstream-canonical-value-replacement-while-folding
  (let* ((world (harness '(:thresholds #(2))))
         (ctx (getf world :ctx)))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result next))
                  (list :kind :accept
                        :value (vector (list :type :text :text "replaced")))))
    (let* ((run (create-agent world (repeated-probe-script 2 '("q" 1))))
           (agent (getf run :agent)))
      (say agent "go")
      (is (= 1 (length (reminders agent))))
      (let ((blocks (tool-result-blocks agent)))
        (is (equal "replaced" (getf (second blocks) :text))))))))

;;; ---------------------------------------------------------------------------
;;; Configuration fails loud
;;; ---------------------------------------------------------------------------

(defun mount-refusal (config)
  "The message CONFIG's load refuses with, or NIL when it is accepted.

The mount records a failed load on its fiber and FIBER-AWAIT re-signals it, which
is this port's shape of the original's rejected `ctx.plugin(…)'."
  (let ((ctx (make-context)))
    (mount-agent-loop-test-dependencies ctx)
    (handler-case
        (progn (plug ctx 'repeat-tool-reminder config) nil)
      (error (condition) (princ-to-string condition)))))

(test rejects-an-empty-thresholds-list
  (let ((message (mount-refusal '(:thresholds #()))))
    (is (not (null message)))
    (is (search "must not be empty" message))))

(test rejects-a-threshold-below-two
  (let ((message (mount-refusal '(:thresholds #(1 3)))))
    (is (not (null message)))
    (is (search "integer >= 2" message))))

(test rejects-a-non-integer-threshold
  (let ((message (mount-refusal '(:thresholds #(2.5)))))
    (is (not (null message)))
    (is (search "integer >= 2" message))))

(test rejects-duplicate-thresholds
  (let ((message (mount-refusal '(:thresholds #(3 3)))))
    (is (not (null message)))
    (is (search "duplicates" message))))

(test rejects-an-invalid-arguments-preview-chars
  (let ((zero (mount-refusal '(:arguments-preview-chars 0)))
        (fractional (mount-refusal '(:arguments-preview-chars 12.5))))
    (is (not (null zero)))
    (is (search "argumentsPreviewChars" zero))
    (is (not (null fractional)))
    (is (search "argumentsPreviewChars" fractional))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests repeat-tool-reminder-suite "Harness repeat-tool-reminder Common Lisp port")
