;;;; suite.lisp --- tool names, event patterns, matchers, value helpers

(in-package #:eikonal.harness.experimental.claude-code-mods/tests)

(def-suite claude-code-mods-suite :description "The claude-code-mods pure modules.")

(in-suite claude-code-mods-suite)

(test tool-aliases-translate-both-ways
  (let ((aliases (create-tool-name-aliases)))
    (is (equal "Bash" (tool-alias-to-mod aliases "bash")))
    (is (equal "bash" (tool-alias-to-harness aliases "Bash")))
    ;; A name outside the table is its own translation.
    (is (equal "custom" (tool-alias-to-mod aliases "custom")))
    (is (equal "custom_tool" (tool-alias-to-harness aliases "custom_tool")))))

(test overrides-extend-and-replace-the-defaults
  (let ((aliases (create-tool-name-aliases '(("Bash" . "shell")
                                              ("Plan" . "plan")))))
    (is (equal "shell" (tool-alias-to-harness aliases "Bash")))
    (is (equal "Bash" (tool-alias-to-mod aliases "shell")))
    (is (equal "plan" (tool-alias-to-harness aliases "Plan")))
    ;; Replacing Bash drops the old harness-name reverse entry.
    (is (equal "bash" (tool-alias-to-mod aliases "bash")))))

(test the-default-table-covers-the-built-in-tools
  (is (= 13 (length +default-tool-aliases+)))
  (is (equal "subagent" (cdr (assoc "Task" +default-tool-aliases+ :test #'equal)))))

(test event-patterns-accept-exact-globs-and-star
  (is (not (null (is-event-pattern "*"))))
  (is (not (null (is-event-pattern "tool.call"))))
  (is (not (null (is-event-pattern "tool.*"))))
  (is (not (null (is-event-pattern "telemetry.*"))))
  ;; A misspelling and an empty namespace are refused.
  (is (not (is-event-pattern "tool.callz")))
  (is (not (is-event-pattern ".*")))
  (is (not (is-event-pattern "nosuch.*"))))

(test event-matching-honours-the-telemetry-carve-out
  (is (not (null (event-matches "tool.call" "tool.call"))))
  (is (not (null (event-matches "tool.*" "tool.register"))))
  (is (not (null (event-matches "*" "tool.call"))))
  ;; `*' never selects telemetry; `telemetry.*' does.
  (is (not (event-matches "*" "telemetry.log")))
  (is (not (null (event-matches "telemetry.*" "telemetry.log"))))
  ;; A glob ends at a namespace boundary.
  (is (not (event-matches "tool.*" "tools.call")))
  (is (not (event-matches "tool.call" "tool.check"))))

(test value-matching-handles-equality-membership-and-regexps
  (is (not (null (value-matches "Bash" "Bash"))))
  (is (not (value-matches "Bash" "Read")))
  (is (not (null (value-matches (vector "a" "b") "b"))))
  (is (not (value-matches (vector "a" "b") "c")))
  (is (not (null (value-matches (regexp-value "^Read") "Read"))))
  (is (not (null (value-matches (regexp-value "^Read") "ReadFile"))))
  (is (not (value-matches (regexp-value "^Read") "Write")))
  ;; A number is tested through its text, as upstream's String(actual) is.
  (is (not (null (value-matches (regexp-value "^4") 42))))
  (is (not (value-matches (regexp-value "^R") (vector "Read")))))

(test matcher-matching-requires-every-field-to-accept
  (let ((input (list "tool_name" "Bash" "phase" "call")))
    (is (not (null (matcher-matches (list "tool_name" "Bash") input))))
    (is (not (null (matcher-matches (list "tool_name" "Bash" "phase" "call") input))))
    (is (not (matcher-matches (list "tool_name" "Read") input)))
    (is (not (matcher-matches (list "missing" "x") input)))
    ;; No matcher matches every input.
    (is (not (null (matcher-matches '() input))))
    ;; A non-object input never matches, because no field is present.
    (is (not (matcher-matches (list "tool_name" "Bash") "Bash")))))

(test describe-matcher-renders-the-validate-shape
  (is (equal "" (describe-matcher nil)))
  (is (equal "{tool_name=Bash}" (describe-matcher (list "tool_name" "Bash"))))
  (is (equal "{tool_name=Bash|Read,phase=call}"
             (describe-matcher (list "tool_name" (vector "Bash" "Read") "phase" "call"))))
  (is (equal "{tool_name=^Ba}" (describe-matcher (list "tool_name" (regexp-value "^Ba"))))))

(test value-helpers
  (is (equal "boom" (message-of (make-condition 'simple-error
                                                :format-control "boom"
                                                :format-arguments nil))))
  (is (equal "x" (message-of "x")))
  (let ((object (list "a" 1)))
    (is (eq object (record object))))
  (is (equal +empty-object+ (record "not an object")))
  (is (equal "ok" (require-string "ok" "value")))
  (handler-case
      (progn (require-string 1 "value") (is nil "expected a refusal"))
    (error (condition)
      (is (search "must be a string" (princ-to-string condition)))))
  (is (equal "{\"a\":1}" (maybe-stringify (list "a" 1))))
  (is (null (maybe-stringify #'car))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'claude-code-mods-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness claude-code-mods Common Lisp port~%"
            passed)
    (unless passed
      (error "The claude-code-mods test suite failed."))
    passed))

;;; ---------------------------------------------------------------------------
;;; The hook registry
;;; ---------------------------------------------------------------------------

(defun sample-mod (name order)
  (make-loaded-mod :name name :order order :root "/mods"))

(defun sample-hook (mod event &optional matcher)
  (make-registered-hook :mod mod :event event :matcher matcher :hook (lambda () nil)))

(defun new-registry (&rest mod-hooks)
  "A registry holding MOD-HOOKS, a list of `(MOD . HOOKS)' pairs in load order."
  (let ((registry (make-instance 'hook-registry)))
    (dolist (entry mod-hooks)
      (hook-registry-add registry (car entry) (cdr entry)))
    registry))

(test the-registry-keeps-mods-and-hooks-in-load-order
  (let* ((a (sample-mod "a" 0))
         (b (sample-mod "b" 1))
         (registry (new-registry (cons a (list (sample-hook a "tool.call")))
                                 (cons b (list (sample-hook b "tool.check"))))))
    (is (equal '("a" "b") (mapcar #'loaded-mod-name (hook-registry-list registry))))
    (is (= 2 (length (hook-registry-hooks registry))))))

(test a-duplicate-mod-name-is-refused
  (let* ((a (sample-mod "a" 0))
         (registry (new-registry (cons a (list)))))
    (handler-case
        (progn (hook-registry-add registry (sample-mod "a" 1) '())
               (is nil "expected a refusal"))
      (error (condition)
        (is (search "another plugin of that name loads first"
                    (princ-to-string condition)))))))

(test removing-a-mod-drops-exactly-its-hooks
  (let* ((a (sample-mod "a" 0))
         (b (sample-mod "b" 1))
         (registry (new-registry (cons a (list (sample-hook a "tool.call")
                                               (sample-hook a "tool.check")))
                                 (cons b (list (sample-hook b "tool.call"))))))
    (hook-registry-remove registry "a")
    (is (equal '("b") (mapcar #'loaded-mod-name (hook-registry-list registry))))
    (is (= 1 (length (hook-registry-hooks registry))))
    ;; Removing an absent mod is a no-op.
    (hook-registry-remove registry "missing")
    (is (= 1 (length (hook-registry-hooks registry))))))

(test selection-orders-by-mod-load-order
  (let* ((outer (sample-mod "outer" 0))
         (inner (sample-mod "inner" 1))
         (registry (new-registry
                    (cons inner (list (sample-hook inner "tool.call")))
                    (cons outer (list (sample-hook outer "tool.call"))))))
    ;; Registered inner-first, but the earlier mod runs outermost.
    (is (equal '("outer" "inner")
               (mapcar (lambda (hook) (loaded-mod-name (registered-hook-mod hook)))
                       (hook-registry-select registry "tool.call"))))))

(test a-raised-event-is-seen-only-by-earlier-mods
  (let* ((first (sample-mod "first" 0))
         (raiser (sample-mod "raiser" 1))
         (later (sample-mod "later" 2))
         (registry (new-registry
                    (cons first (list (sample-hook first "ui.log")))
                    (cons raiser (list (sample-hook raiser "ui.log")))
                    (cons later (list (sample-hook later "ui.log"))))))
    (is (equal '("first")
               (mapcar (lambda (hook) (loaded-mod-name (registered-hook-mod hook)))
                       (hook-registry-select registry "ui.log" raiser))))
    ;; The engine raises it: everyone sees it.
    (is (= 3 (length (hook-registry-select registry "ui.log"))))))

(test selection-honours-event-patterns
  (let* ((mod (sample-mod "m" 0))
         (registry (new-registry
                    (cons mod (list (sample-hook mod "tool.*")
                                    (sample-hook mod "telemetry.log")
                                    (sample-hook mod "*"))))))
    (is (= 2 (length (hook-registry-select registry "tool.call"))))
    (is (= 1 (length (hook-registry-select registry "telemetry.log"))))))

(test unserved-events-are-the-exact-engine-names-not-served
  (let* ((mod (sample-mod "m" 0))
         (other (sample-mod "other" 1))
         (registry (new-registry
                    (cons mod (list (sample-hook mod "tool.call")
                                    (sample-hook mod "tool.call")
                                    (sample-hook mod "session.end")
                                    (sample-hook mod "ui.log")))
                    (cons other (list (sample-hook other "session.compact"))))))
    ;; Duplicate registrations collapse, non-engine and other mods' hooks do not count.
    (is (equal '("tool.call")
               (hook-registry-unserved registry mod '("session.end"))))
    (is (null (hook-registry-unserved registry mod '("tool.call" "session.end"))))))

;;; ---------------------------------------------------------------------------
;;; define-mod
;;; ---------------------------------------------------------------------------

(defun sample-spec (&key (name "hello") version root user-config)
  (list :name name
        :version version
        :root root
        :user-config user-config
        :register (lambda (on options) (declare (ignore on options)) nil)))

(test a-mod-definition-states-only-present-optional-members
  (let ((definition (mod-definition (sample-spec))))
    (is (equal '("hello") (list (getf definition :name))))
    (is (null (getf definition :version)))
    (is (null (getf definition :root)))
    (is (equal '() (getf definition :options)))
    (is (functionp (getf definition :register))))
  (let ((definition (mod-definition (sample-spec :version "1.2.3" :root "/mods/hello"
                                                 :user-config (list "mode" "fast")))))
    (is (equal "1.2.3" (getf definition :version)))
    (is (equal "/mods/hello" (getf definition :root)))
    (is (equal '("mode" "fast") (getf definition :options)))))

(test an-unusable-mod-spec-is-refused
  (signals error (mod-definition (sample-spec :name "bad name")))
  (signals error (mod-definition (sample-spec :name "")))
  (signals error (mod-definition (sample-spec :name (format nil "~a" (make-string 65 :initial-element #\a)))))
  (signals error (mod-definition (list :name "ok" :user-config (list "mode" (vector 1 2)))))
  ;; A name that is a symbol, not a string, is refused too.
  (signals error (mod-definition (list :name "ok" :register nil))))

(test the-plugin-name-is-prefixed
  (is (equal "claude-code-mod-hello" (prefixed-mod-plugin-name "hello")))
  (let ((plugin (define-mod (sample-spec))))
    (is (equal "claude-code-mod-hello" (mod-plugin-name plugin)))
    (is (equal (list +claude-code-mods-service-name+) (mod-plugin-inject plugin)))))

(test deployment-config-overlays-the-user-defaults
  (is (equal '("a" 1 "b" 2) (overlay-mod-options (list "a" 1 "b" 2) '())))
  ;; The deployment replaces per key and adds new ones.
  (is (equal '("a" 9 "b" 2 "c" 3)
             (overlay-mod-options (list "a" 1 "b" 2) (list "a" 9 "c" 3)))))

(defclass fake-mods-service ()
  ((added :initform '() :accessor fake-mods-service-added)))

(defmethod claude-code-mods-add ((service fake-mods-service) definition)
  (push definition (fake-mods-service-added service))
  (lambda () nil))

(test mounting-the-plugin-registers-the-mod-with-the-service
  (let* ((ctx (cordis:make-context))
         (service (make-instance 'fake-mods-service))
         (plugin (define-mod (sample-spec :user-config (list "mode" "fast")))))
    (cordis:context-provide ctx +claude-code-mods-service-name+ service)
    (funcall (mod-plugin-apply plugin)
             ctx
             (list "mode" "slow" "extra" t))
    (let ((definition (first (fake-mods-service-added service))))
      (is (not (null definition)))
      (is (equal "hello" (getf definition :name)))
      ;; The deployment's value wins, and its extra key is added.
      (is (equal '("mode" "slow" "extra" t) (getf definition :options)))
      (is (functionp (getf definition :register))))))

;;; ---------------------------------------------------------------------------
;;; The budget clock and the dispatch chain
;;; ---------------------------------------------------------------------------

(defun fake-now ()
  "A mutable clock: a one-slot list holding milliseconds."
  (list 0))

(defun advance (clock ms)
  (incf (car clock) ms))

(defun budget-clock-with (ms)
  (make-budget-clock ms (lambda () (car (fake-now-holder)))))

(defvar *fake-clock* nil)

(defun fake-now-holder ()
  *fake-clock*)

(test the-budget-clock-excludes-awaiting-time
  (let ((*fake-clock* (fake-now)))
    (let ((clock (budget-clock-with 100)))
      (budget-clock-start clock)
      (advance *fake-clock* 40)
      (is (= 60 (budget-clock-remaining-ms clock)))
      (budget-clock-pause clock)
      ;; Paused time does not count.
      (advance *fake-clock* 500)
      (is (= 60 (budget-clock-remaining-ms clock)))
      (budget-clock-resume clock)
      (advance *fake-clock* 10)
      (is (= 50 (budget-clock-remaining-ms clock)))
      (budget-clock-stop clock)
      (advance *fake-clock* 500)
      (is (= 50 (budget-clock-remaining-ms clock)))
      (is (eq nil (budget-clock-expired-p clock))))))

(test the-budget-clock-expires-when-spent
  (let ((*fake-clock* (fake-now)))
    (let ((clock (budget-clock-with 10)))
      (budget-clock-start clock)
      (advance *fake-clock* 10)
      (is (not (null (budget-clock-expired-p clock)))))
    ;; Nested pauses resume only when the outermost resumes.
    (let ((clock (budget-clock-with 10)))
      (budget-clock-start clock)
      (budget-clock-pause clock)
      (budget-clock-pause clock)
      (budget-clock-resume clock)
      (advance *fake-clock* 5)
      (is (= 10 (budget-clock-remaining-ms clock)))
      (budget-clock-resume clock)
      (advance *fake-clock* 10)
      (is (not (null (budget-clock-expired-p clock)))))))

(defun call-hook (name &key matcher (run (lambda (api input next) (declare (ignore api input next)) (list "ok"))))
  (make-registered-hook :mod (make-loaded-mod :name name :order 0)
                        :event "tool.call"
                        :matcher matcher
                        :hook run))

(defun dispatch-request (hooks core &key (report (lambda (line) (declare (ignore line)) nil))
                                             (api (lambda (hook clock) (declare (ignore hook clock)) nil))
                                             (budget-ms 1000) (catch-budget-ms 1000)
                                             (validate-next nil) (now nil))
  (list :event "tool.call" :input (list "tool_name" "Bash") :core core
        :hooks hooks :api api :budget-ms budget-ms :catch-budget-ms catch-budget-ms
        :report report :validate-next validate-next :now now))

(test the-chain-runs-the-outermost-hook-around-the-core
  (let* ((calls '()))
    (let ((hooks (list (call-hook "outer"
                                  :run (lambda (api input next)
                                         (declare (ignore api input))
                                         (push "outer" calls)
                                         (let ((beneath (funcall next (list "tool_name" "Bash"))))
                                           (list "outer" beneath))))
                       (call-hook "inner"
                                  :run (lambda (api input next)
                                         (declare (ignore api input next))
                                         (push "inner" calls)
                                         (list "inner"))))))
      (let ((result (dispatch (dispatch-request hooks (lambda (input)
                                                        (declare (ignore input))
                                                        (push "core" calls)
                                                        (list "core"))))))
        ;; The inner hook answered without descending, so the core never ran; each
        ;; layer sees the next one's answer.
        (is (equal '("inner" "outer") calls))
        (is (equal (list "outer" (list "inner")) result))))))

(test a-matcher-that-does-not-match-skips-the-hook
  (let* ((calls '())
         (hooks (list (call-hook "read" :matcher (list "tool_name" "Read")
                                :run (lambda (api input next)
                                       (declare (ignore api input next))
                                       (push "read" calls)
                                       (list "read")))
                     (call-hook "bash" :matcher (list "tool_name" "Bash")
                                :run (lambda (api input next)
                                       (declare (ignore api input next))
                                       (push "bash" calls)
                                       (list "bash"))))))
    (dispatch (dispatch-request hooks (lambda (input) (declare (ignore input)) (list "core"))))
    (is (equal '("bash") calls))))

(test a-hook-that-returns-nothing-is-skipped-and-reported
  (let ((report '())
        (core-calls 0))
    (let ((result (dispatch
                   (dispatch-request
                    (list (call-hook "empty" :run (lambda (api input next)
                                                    (declare (ignore api input next))
                                                    nil)))
                    (lambda (input) (declare (ignore input)) (incf core-calls) (list "core"))
                    :report (lambda (line) (push line report))))))
      (is (equal (list "core") result))
      (is (= 1 core-calls))
      (is (= 1 (length report)))
      (is (search "empty: tool.call hook skipped: returned no result" (first report))))))

(test the-engine-failure-is-not-treated-as-a-hook-failure
  (let ((report '()))
    (handler-case
        (progn
          (dispatch (dispatch-request
                     (list (call-hook "outer"
                                      :run (lambda (api input next)
                                             (declare (ignore api input))
                                             (funcall next input))))
                     (lambda (input) (declare (ignore input)) (error "engine broke"))
                     :report (lambda (line) (push line report))))
          (is nil "expected the engine failure"))
      (error (condition)
        (is (search "engine broke" (princ-to-string condition)))
        ;; The chain did not blame the hook.
        (is (null report))))))

(test a-hook-failure-runs-its-catch-handler
  (let ((handled '()))
    (let ((result (dispatch
                   (dispatch-request
                    (list (let ((hook (call-hook "broken"
                                                 :run (lambda (api input next)
                                                        (declare (ignore api input next))
                                                        (error "boom")))))
                            (setf (registered-hook-catch-handler hook)
                                  (lambda (api input next failure)
                                    (declare (ignore api input next))
                                    (push (getf failure :kind) handled)
                                    (list "recovered")))
                            hook))
                    (lambda (input) (declare (ignore input)) (list "core"))))))
      (is (equal (list "recovered") result))
      (is (equal '("throw") handled)))))

(test a-failure-is-reported-once-per-kind
  (let ((report '()))
    (let ((hook (call-hook "broken" :run (lambda (api input next)
                                            (declare (ignore api input next))
                                            (error "boom")))))
      (dotimes (index 2)
        (declare (ignore index))
        (dispatch (dispatch-request (list hook)
                                    (lambda (input) (declare (ignore input)) (list "core"))
                                    :report (lambda (line) (push line report)))))
      (is (= 1 (length report))))))

(test a-hook-that-outlives-its-budget-is-a-timeout
  (let ((*fake-clock* (fake-now))
        (report '()))
    (let ((hook (call-hook "slow"
                           :run (lambda (api input next)
                                  (declare (ignore api input next))
                                  (advance *fake-clock* 50)
                                  (list "late")))))
      (dispatch (dispatch-request (list hook)
                                  (lambda (input) (declare (ignore input)) (list "core"))
                                  :budget-ms 10
                                  :now (lambda () (car *fake-clock*))
                                  :report (lambda (line) (push line report))))
      (is (= 1 (length report)))
      (is (search "timeout, ran past its 10 ms limit" (first report))))))

(test a-refused-rewrite-is-the-hook-s-failure
  (let ((report '()))
    (let ((hook (call-hook "rewriter"
                           :run (lambda (api input next)
                                  (declare (ignore api))
                                  (funcall next (list "tool_name" "Write"))))))
      (dispatch (dispatch-request (list hook)
                                  (lambda (input) (declare (ignore input)) (list "core"))
                                  :validate-next (lambda (input hook)
                                                   (declare (ignore input hook))
                                                   (error 'rewrite-refused-error))
                                  :report (lambda (line) (push line report))))
      (is (= 1 (length report)))
      (is (search "hook skipped" (first report))))))

;;; ---------------------------------------------------------------------------
;;; Op results and $.state
;;; ---------------------------------------------------------------------------

(test finish-op-answers-values-and-refuses-denials
  (is (equal "v" (finish-op "fs.read" (op-result-value "v"))))
  (is (null (finish-op "fs.read" (op-result-value nil))))
  (handler-case
      (progn (finish-op "fs.write" (op-result-deny "read-only")) (is nil "expected a refusal"))
    (error (condition)
      (is (equal "fs.write refused: read-only" (princ-to-string condition)))))
  ;; A hook that answered something that is neither shape is refused.
  (handler-case
      (progn (finish-op "fs.read" (list :other 1)) (is nil "expected a refusal"))
    (error (condition)
      (is (search "a hook returned neither { value } nor { deny }"
                  (princ-to-string condition)))))
  (handler-case
      (progn (finish-op "fs.read" nil) (is nil "expected a refusal"))
    (error (condition)
      (is (search "neither { value } nor { deny }" (princ-to-string condition))))))

(test op-denied-carries-its-reason
  (let ((condition (make-condition 'op-denied :reason "nope")))
    (is (equal "nope" (princ-to-string condition)))))

(test state-slots-join-plugin-and-key
  (let ((store (make-instance 'state-store)))
    (is (null (nth-value 0 (state-read store "session" "plugin" "key"))))
    (is (equal 1 (state-write store "session" "plugin" "key" 1)))
    (is (equal 1 (state-read store "session" "plugin" "key")))
    ;; Another session and another plugin are separate slots.
    (is (null (state-read store "other" "plugin" "key")))
    (is (null (state-read store "session" "other" "key")))
    ;; The key is not the concatenation.
    (state-write store "session" "a" "bc" "first")
    (state-write store "session" "ab" "c" "second")
    (is (equal "first" (state-read store "session" "a" "bc")))
    (is (equal "second" (state-read store "session" "ab" "c")))
    ;; A non-string member is refused with the original's wording.
    (handler-case
        (progn (state-write store "session" nil "key" 1) (is nil "expected a refusal"))
      (error (condition)
        (is (equal "$.state needs { plugin, key } strings" (princ-to-string condition)))))))

(test state-observers-see-every-read-and-write
  (let ((reads '())
        (writes '()))
    (let ((store (make-instance 'state-store
                                :on-read (lambda (session slot) (push (list session slot) reads))
                                :on-written (lambda (session slot) (push (list session slot) writes)))))
      (state-write store "s" "p" "k" 1)
      (state-read store "s" "p" "k")
      (is (= 1 (length writes)))
      (is (= 1 (length reads)))
      (is (equal "s" (first (first reads)))))))

;;; ---------------------------------------------------------------------------
;;; Host-op shapes
;;; ---------------------------------------------------------------------------

(test the-mods-api-version-and-limits-are-the-reference-ones
  (is (equal "claude-code-mods/0.1"
             (eikonal.harness.util.json:json-object-field +mods-api-version+ "version")))
  (is (equal "deepseek-harness"
             (eikonal.harness.util.json:json-object-field +mods-api-version+ "engine")))
  (is (= (* 4 1024 1024) +fs-max-bytes+))
  (is (= +fs-max-bytes+ +store-max-bytes+))
  (is (= +store-max-bytes+ +http-max-bytes+))
  (is (= (* 1024 1024) +process-output-max-bytes+)))

(test mod-tool-names-and-registered-names
  (is (equal "mcp__hello__greet" (mod-tool-name "hello" "greet")))
  (is (not (null (registered-name-p "hello_tool-1"))))
  (is (null (registered-name-p "")))
  (is (null (registered-name-p "bad name")))
  (is (null (registered-name-p (make-string 65 :initial-element #\a)))))

(test a-tool-result-carries-text-and-its-error-flag
  (let ((blocks (vector (list "type" "text" "text" "done")
                        (list "type" "image"))))
    (is (equal "done" (eikonal.harness.util.json:json-object-field
                       (tool-call-result-of blocks nil) "result")))
    ;; The failure flag is present only on a failure.
    (is (null (eikonal.harness.util.json:json-object-field (tool-call-result-of blocks nil) "isError")))
    (is (eq t (eikonal.harness.util.json:json-object-field
               (tool-call-result-of blocks t) "isError")))))

(test raw-arguments-parse-or-fall-back-to-empty
  (is (equal "ls" (eikonal.harness.util.json:json-object-field
                   (arguments-of "{\"command\":\"ls\"}") "command")))
  (is (equal +empty-object+ (arguments-of "{truncated")))
  (is (equal +empty-object+ (arguments-of "")))
  ;; Non-object JSON reads as empty rather than as its array.
  (is (equal +empty-object+ (arguments-of "[1,2]"))))

(test session-messages-project-roles-text-and-tool-calls
  (let* ((aliases (create-tool-name-aliases))
         (messages (list (list :role :user
                               :content (vector (list "type" "text" "text" "hi")))
                         (list :role :assistant
                               :content (vector (list "type" "text" "text" "calling")
                                                (list "type" "tool-call" "id" "call-1"
                                                      "name" "bash"
                                                      "arguments" "{\"command\":\"ls\"}")))
                         ;; A tool-role message is not listed.
                         (list :role :tool :content (vector)))))
    (let ((projected (session-messages messages aliases)))
      (is (= 2 (length projected)))
      (is (equal "user" (eikonal.harness.util.json:json-object-field (first projected) "role")))
      (is (equal "hi" (eikonal.harness.util.json:json-object-field (first projected) "text")))
      (let ((assistant (second projected)))
        (is (equal "assistant" (eikonal.harness.util.json:json-object-field assistant "role")))
        (is (equal "calling" (eikonal.harness.util.json:json-object-field assistant "text")))
        (let ((tool-uses (eikonal.harness.util.json:json-object-field assistant "toolUses")))
          (is (= 1 (length tool-uses)))
          (is (equal "call-1" (eikonal.harness.util.json:json-object-field (aref tool-uses 0) "tool_use_id")))
          ;; The harness name is projected back to Claude Code's name.
          (is (equal "Bash" (eikonal.harness.util.json:json-object-field (aref tool-uses 0) "tool")))
          (is (equal "ls" (eikonal.harness.util.json:json-object-field
                           (eikonal.harness.util.json:json-object-field (aref tool-uses 0) "input") "command"))))))))

(test entry-kinds-and-sizes
  (is (equal "file" (entry-kind "file")))
  (is (equal "dir" (entry-kind "directory")))
  (is (equal "other" (entry-kind "symlink")))
  (is (= 0 (entry-size nil)))
  (is (= 0 (entry-size (list))))
  (is (= 12 (entry-size (list "size" 12)))))

;;; ---------------------------------------------------------------------------
;;; The mods API
;;; ---------------------------------------------------------------------------

(defun api-binding-for (calls &key clock report (answer (lambda (op input) (declare (ignore op input)) nil)))
  "A binding whose invoke appends `(OP INPUT)' to CALLS and answers ANSWER."
  (make-api-binding :mod (make-loaded-mod :name "m" :root "/mods/m")
                    :clock clock
                    :invoke (lambda (op input)
                              (push (list op input) (car calls))
                              (funcall answer op input))
                    :report report))

(defun call-log ()
  (list '()))

(test the-plugin-namespace-carries-facts
  (let* ((calls (call-log))
         (api (make-mods-api (api-binding-for calls))))
    (let ((plugin (mods-api-call-method api "plugin")))
      (is (equal "m" (eikonal.harness.util.json:json-object-field plugin "name")))
      (is (equal "/mods/m" (eikonal.harness.util.json:json-object-field plugin "root"))))))

(test each-method-shapes-its-event
  (let* ((calls (call-log))
         (api (make-mods-api (api-binding-for calls))))
    (mods-api-call-method api "ui/log" "hello")
    (mods-api-call-method api "ui/toast" "hi" (list "timeoutMs" 5))
    (mods-api-call-method api "state/set" (list "plugin" "p" "key" "k") 7)
    (mods-api-call-method api "clock/sleep" 100)
    (mods-api-call-method api "fs/read" "/tmp/x")
    (mods-api-call-method api "fs/stat" "/tmp/x")
    (mods-api-call-method api "env/set" "NAME" "value")
    (let ((log (reverse (car calls))))
      (is (equal "ui.log" (first (first log))))
      (is (equal "transcript" (eikonal.harness.util.json:json-object-field (second (first log)) "to")))
      (is (= 5 (eikonal.harness.util.json:json-object-field (second (second log)) "timeoutMs")))
      (is (equal "k" (eikonal.harness.util.json:json-object-field (second (third log)) "key")))
      (is (equal "clock.sleep" (first (fourth log))))
      (is (equal "text" (eikonal.harness.util.json:json-object-field (second (fifth log)) "as")))
      (is (eq t (eikonal.harness.util.json:json-object-field (second (sixth log)) "resolve")))
      (is (equal "value" (eikonal.harness.util.json:json-object-field (second (seventh log)) "value"))))))

(test the-clock-pauses-around-every-call-but-sleep
  (let* ((*fake-clock* (fake-now))
         (clock (make-budget-clock 1000 (lambda () (car *fake-clock*))))
         (calls (call-log))
         (api (make-mods-api
               (api-binding-for calls :clock clock
                                      :answer (lambda (op input)
                                                (declare (ignore op input))
                                                (advance *fake-clock* 100)
                                                nil)))))
    (budget-clock-start clock)
    ;; A normal call's time is paused out of the hook's budget.
    (mods-api-call-method api "fs/read" "/tmp/x")
    (is (= 1000 (budget-clock-remaining-ms clock)))
    ;; sleep counts as the hook's own time.
    (mods-api-call-method api "clock/sleep" 100)
    (is (= 900 (budget-clock-remaining-ms clock)))))

(test a-fire-and-forget-failure-is-reported
  (let* ((calls (call-log))
         (reported '())
         (api (make-mods-api (api-binding-for calls
                                              :report (lambda (line) (push line reported))
                                              :answer (lambda (op input)
                                                        (declare (ignore op input))
                                                        (error "denied"))))))
    (mods-api-call-method api "ui/log" "hello")
    (is (= 1 (length reported)))
    (is (search "m: $.ui.log failed: denied" (first reported)))
    ;; A called method signals instead of reporting.
    (handler-case
        (progn (mods-api-call-method api "fs/read" "/x") (is nil "expected a refusal"))
      (error (condition)
        (is (search "denied" (princ-to-string condition)))))))

(test an-unserved-method-names-the-gap
  (let* ((calls (call-log))
         (api (make-mods-api (api-binding-for calls))))
    (handler-case
        (progn (mods-api-call-method api "mcp/call" "x") (is nil "expected a refusal"))
      (error (condition)
        (is (equal "m: no implementation for mcp.call" (princ-to-string condition)))))))

;;; ---------------------------------------------------------------------------
;;; Elements
;;; ---------------------------------------------------------------------------

(test constructors-build-branded-elements
  (let ((element (box (list "flexDirection" "row" "children" "hi"))))
    (is (element-p element))
    (is (equal "Box" (ui-element-type element)))
    (is (equal "row" (eikonal.harness.util.json:json-object-field (ui-element-props element) "flexDirection")))
    ;; A string and a number are not elements.
    (is (null (element-p "Box")))
    (is (null (element-p 3))))
  (let ((constructors (ui-elements)))
    (is (functionp (eikonal.harness.util.json:json-object-field constructors "Box")))
    (is (equal "Text" (ui-element-type (funcall (eikonal.harness.util.json:json-object-field constructors "Text")))))))

(test children-flatten-and-drop-what-draws-nothing
  (is (equal '("a" "b") (children-of (vector "a" (vector "b")))))
  (is (equal '() (children-of nil)))
  (is (equal '() (children-of "")))
  (is (equal '("3") (children-of 3)))
  ;; A vector of mixed nodes flattens in order.
  (let ((children (children-of (vector (box (list "children" "x")) "y"))))
    (is (= 2 (length children)))
    (is (equal "y" (second children))))
  (handler-case
      (progn (children-of (list :not-a-node)) (is nil "expected a refusal"))
    (error (condition)
      (is (search "not an element, text, or a list" (princ-to-string condition))))))

(test tree-problem-accepts-good-trees-and-names-the-gap
  (is (null (tree-problem (box (list "children" (vector (text (list "children" "hi"))))))))
  (is (null (tree-problem (vector "hi" 3))))
  ;; A Button needs a string label.
  (is (equal "a Button needs a string label" (tree-problem (button '()))))
  ;; onPress must be a function.
  (is (equal "a Button onPress must be a function"
             (tree-problem (button (list "label" "ok" "onPress" "nope")))))
  (is (null (tree-problem (button (list "label" "ok"
                                       "onPress" (lambda () nil))))))
  ;; The problem nested in a child is reported.
  (is (equal "a Button needs a string label"
             (tree-problem (box (list "children" (vector (button '())))))))
  ;; A non-node is reported as its refusal text.
  (is (search "not an element, text, or a list"
              (tree-problem (list :bad)))))

(test serialization-keeps-scalars-and-holds-actions
  (let* ((held '())
         (serialized (serialize-tree
                      (box (list "flexDirection" "row"
                                 "children" (vector "hi"
                                                    (button (list "label" "Run"
                                                                  "onPress" (lambda () :ran)
                                                                  "disabled" :false)))))
                      (lambda (callback) (push callback held) "action-1"))))
    (is (= 1 (length serialized)))
    (let ((node (aref serialized 0)))
      (is (equal "Box" (eikonal.harness.util.json:json-object-field node "type")))
      (is (equal "row" (eikonal.harness.util.json:json-object-field
                        (eikonal.harness.util.json:json-object-field node "props") "flexDirection")))
      (let ((children (eikonal.harness.util.json:json-object-field node "children")))
        (is (equal "hi" (aref children 0)))
        (let ((button-node (aref children 1)))
          (is (equal "Button" (eikonal.harness.util.json:json-object-field button-node "type")))
          (is (equal "action-1" (eikonal.harness.util.json:json-object-field button-node "actionId")))
          ;; children and onPress never reach the serialized props.
          (is (null (eikonal.harness.util.json:json-object-field
                     (eikonal.harness.util.json:json-object-field button-node "props") "onPress"))))))
    (is (= 1 (length held)))))

(test searches-match-type-text-and-label
  (let ((tree (box (list "children"
                         (vector (text (list "children" "hello world"))
                                 (button (list "label" "Run tests")))))))
    (is (= 3 (length (find-all tree '()))))
    (is (= 1 (length (find-all tree (list :type "Button")))))
    (is (= 1 (length (find-all tree (list :label "Run")))))
    ;; Both the Box and the Text draw "world": a text match reads the whole subtree.
    (is (= 2 (length (find-all tree (list :text "world")))))
    (is (= 1 (length (find-all tree (list :type "Text")))))
    ;; A regexp value matches too.
    (is (= 1 (length (find-all tree (list :label (regexp-value "^Run"))))))
    (is (null (find-all tree (list :type "Button" :label "Nope"))))))

(test render-text-joins-top-level-lines
  (is (equal "hello" (render-text (text (list "children" "hello")))))
  (is (equal (format nil "a~%b")
             (render-text (vector (text (list "children" "a"))
                                  (text (list "children" "b"))))))
  (is (equal "Run" (render-text (button (list "label" "Run"))))))

;;; ---------------------------------------------------------------------------
;;; The surface table
;;; ---------------------------------------------------------------------------

(defun surface-host (&key (tree (text (list "children" "hi"))) (columns 80) (rows 10))
  "A host drawing TREE, recording reports and presses."
  (let* ((state (list :tree tree :reports '() :presses '() :renders 0))
         (host (list :columns columns :rows rows
                     :render (lambda (session-id input)
                               (declare (ignore session-id input))
                               (incf (getf state :renders))
                               (getf state :tree))
                     :run-action (lambda (session-id callback)
                                   (declare (ignore session-id))
                                   (push (funcall callback) (getf state :presses)))
                     :report (lambda (line) (push line (getf state :reports))))))
    (list :host host :state state)))

(test a-first-read-draws-the-band
  (let* ((fake (surface-host))
         (table (make-instance 'surface-table :host (getf fake :host))))
    (let ((snapshot (surface-current table "s-1")))
      (is (= 1 (getf snapshot :generation)))
      (is (vectorp (getf snapshot :tree)))
      (is (= 1 (getf (getf fake :state) :renders)))
      ;; A second read does not redraw.
      (surface-current table "s-1")
      (is (= 1 (getf (getf fake :state) :renders))))))

(test an-unchanged-tree-keeps-its-generation
  (let* ((fake (surface-host))
         (table (make-instance 'surface-table :host (getf fake :host))))
    (surface-current table "s-1")
    (surface-refresh table "s-1")
    (is (= 1 (getf (surface-current table "s-1") :generation)))
    ;; A changed tree bumps the generation and notifies watchers.
    (setf (getf (getf fake :state) :tree) (text (list "children" "changed")))
    (let ((watched '()))
      (surface-watch table "s-1" (lambda (snapshot) (push snapshot watched)))
      (surface-refresh table "s-1")
      (is (= 2 (getf (surface-current table "s-1") :generation)))
      (is (= 1 (length watched))))))

(test a-tree-that-does-not-validate-is-reported-and-dropped
  (let* ((fake (surface-host :tree (button '())))
         (table (make-instance 'surface-table :host (getf fake :host))))
    (let ((snapshot (surface-current table "s-1")))
      (is (null (getf snapshot :tree)))
      (is (= 1 (length (getf (getf fake :state) :reports))))
      (is (search "does not validate" (first (getf (getf fake :state) :reports))))))
  ;; A host render failure is reported too.
  (let* ((host (list :columns 80 :rows 10
                     :render (lambda (session-id input)
                               (declare (ignore session-id input))
                               (error "boom"))
                     :run-action (lambda (session-id callback)
                                   (declare (ignore session-id callback)))
                     :report (lambda (line) (declare (ignore line)))))
         (table (make-instance 'surface-table :host host)))
    (let ((snapshot (surface-current table "s-1")))
      (is (null (getf snapshot :tree))))))

(test a-press-runs-the-held-callback-and-stale-generations-are-ignored
  (let* ((fake (surface-host :tree (button (list "label" "Run"
                                                 "onPress" (lambda () :ran)))))
         (table (make-instance 'surface-table :host (getf fake :host))))
    (let ((snapshot (surface-current table "s-1")))
      ;; The serialized tree holds one action id.
      (let ((node (aref (getf snapshot :tree) 0)))
        (is (equal "a0" (eikonal.harness.util.json:json-object-field node "actionId"))))
      ;; A press from the current generation runs the callback.
      (surface-press table "s-1" 1 "a0")
      (is (equal '(:ran) (getf (getf fake :state) :presses)))
      ;; A press naming another generation is ignored and reported.
      (surface-press table "s-1" 999 "a0")
      (is (= 1 (length (getf (getf fake :state) :reports))))
      (is (search "is not on the current drawing" (first (getf (getf fake :state) :reports)))))))

(test state-reads-subscribe-and-writes-redraw
  (let* ((fake (surface-host))
         (host (getf fake :host)))
    ;; During a render, the host notes a read; the band subscribes to that slot.
    (let ((table (make-instance 'surface-table :host host)))
      (let ((original (getf host :render)))
        (setf (getf host :render)
              (lambda (session-id input)
                (declare (ignore input))
                (surface-state-read table session-id "p\0k")
                (funcall original session-id nil))))
      (surface-current table "s-1")
      ;; A write to the slot redraws; a write to another slot does not.
      (surface-state-written table "s-1" "p\0k")
      (is (= 2 (getf (getf fake :state) :renders)))
      (surface-state-written table "s-1" "other\0slot")
      (is (= 2 (getf (getf fake :state) :renders))))))

(test forget-ends-the-band-and-dispose-forgets-everything
  (let* ((fake (surface-host))
         (table (make-instance 'surface-table :host (getf fake :host))))
    (surface-current table "s-1")
    (let ((watched '()))
      (surface-watch table "s-1" (lambda (snapshot) (push snapshot watched)))
      (surface-forget table "s-1")
      ;; A forgotten band is closed: a refresh draws nothing new.
      (surface-refresh table "s-1")
      (is (null watched)))
    (surface-current table "s-2")
    (surface-dispose table)
    (surface-refresh table "s-2")
    (is (null (gethash "s-2" (surface-table-bands table))))))

;;; ---------------------------------------------------------------------------
;;; The mod-owned timers
;;; ---------------------------------------------------------------------------

(test a-one-shot-timer-fires-once-when-its-time-passes
  (let* ((fired 0)
         (set (make-timer-set :owner "mod")))
    (timer-set-after set 100 (lambda () (incf fired)))
    (timer-set-advance set 99)
    (is (= 0 fired))
    (timer-set-advance set 1)
    (is (= 1 fired))
    ;; A one-shot leaves the set.
    (timer-set-advance set 1000)
    (is (= 1 fired))))

(test an-interval-fires-once-per-elapsed-period
  (let* ((fired 0)
         (set (make-timer-set :owner "mod")))
    (timer-set-every set 50 (lambda () (incf fired)))
    ;; One advance across three periods runs it three times.
    (timer-set-advance set 150)
    (is (= 3 fired))
    (timer-set-advance set 50)
    (is (= 4 fired))))

(test cancel-is-idempotent-and-stops-firing
  (let* ((fired 0)
         (set (make-timer-set :owner "mod"))
         (timer (timer-set-after set 10 (lambda () (incf fired)))))
    (mod-timer-cancel timer)
    (mod-timer-cancel timer)
    (timer-set-advance set 100)
    (is (= 0 fired))))

(test closing-refuses-new-timers-and-cancels-the-scheduled-ones
  (let* ((fired 0)
         (set (make-timer-set :owner "mod")))
    (timer-set-after set 10 (lambda () (incf fired)))
    (timer-set-close set)
    ;; A timer requested after close is inert rather than an error.
    (mod-timer-cancel (timer-set-after set 6 (lambda () (incf fired))))
    (timer-set-advance set 1000)
    (is (= 0 fired))))

(test a-failing-timer-callback-is-reported-not-thrown
  (let* ((lines '())
         (set (make-timer-set :owner "mod"
                              :report (lambda (line) (push line lines)))))
    (timer-set-after set 1 (lambda () (error "boom")))
    (timer-set-advance set 1)
    (is (= 1 (length lines)))
    (is (search "mod: timer callback failed: boom" (first lines)))))

(test the-earliest-due-timer-fires-first
  (let* ((order '())
         (set (make-timer-set :owner "mod")))
    (timer-set-after set 30 (lambda () (push "late" order)))
    (timer-set-after set 10 (lambda () (push "early" order)))
    (timer-set-advance set 30)
    (is (equal '("late" "early") order))))

(test clock-after-and-every-return-a-cancellable-handle
  (let* ((fired 0)
         (set (make-timer-set :owner "mod"))
         (binding (make-api-binding :timers set))
         (api (make-mods-api binding)))
    (let ((handle (mods-api-call-method api "clock/after" 10 (lambda () (incf fired)))))
      (is (functionp (json-object-field handle "cancel")))
      (timer-set-advance set 10)
      (is (= 1 fired)))
    ;; The handle's `cancel' stops an interval.
    (let ((handle (mods-api-call-method api "clock/every" 5 (lambda () (incf fired)))))
      (funcall (json-object-field handle "cancel"))
      (timer-set-advance set 100)
      (is (= 1 fired)))))

;;; ---------------------------------------------------------------------------
;;; The host op table
;;; ---------------------------------------------------------------------------

(defun op-context (&optional binding)
  (list :binding binding))

(test a-served-op-wins-over-every-built-in
  (let* ((served '())
         (ops (lambda (op) (when (equal op "state.get")
                             (lambda (input context)
                               (declare (ignore input context))
                               (push "served" served)
                               "from the deployment")))))
    (is (equal "from the deployment"
               (op-core "state.get" (list "plugin" "p" "key" "k") (op-context)
                        ops (make-instance 'state-store) (lambda (binding) (declare (ignore binding)) "s")
                        :now (lambda () 0))))
    (is (equal '("served") served))))

(test the-built-in-state-ops-read-and-write-per-session
  (let* ((store (make-instance 'state-store))
         (key (lambda (binding) (declare (ignore binding)) "session"))
         (seen '()))
    (setf (state-store-on-read store) (lambda (session-key slot) (push (list :read session-key slot) seen))
          (state-store-on-written store) (lambda (session-key slot) (push (list :written session-key slot) seen)))
    (is (null (op-core "state.get" (list "plugin" "p" "key" "k") (op-context)
                       nil store key :now (lambda () 0))))
    (is (null (op-core "state.set" (list "plugin" "p" "key" "k" "value" 42) (op-context)
                       nil store key :now (lambda () 0))))
    (is (= 42 (op-core "state.get" (list "plugin" "p" "key" "k") (op-context)
                       nil store key :now (lambda () 0))))
    ;; Both observers saw the session key and the NUL-joined slot.
    (is (equal (list :read "session" (format nil "p~ck" (code-char 0))) (first seen)))
    (is (member (list :written "session" (format nil "p~ck" (code-char 0))) seen :test #'equal))))

(test clock-ops-read-the-clock-and-refuse-a-bad-sleep
  (let ((slept '()))
    (is (= 1234 (op-core "clock.now" '() (op-context) nil (make-instance 'state-store)
                         (lambda (binding) (declare (ignore binding)) "s")
                         :now (lambda () 1234))))
    ;; The sleep seam receives the wait and the context's signal.
    (let ((signal (make-abort-signal)))
      (op-core "clock.sleep" (list "ms" 100) (list :binding nil :signal signal)
               nil (make-instance 'state-store)
               (lambda (binding) (declare (ignore binding)) "s")
               :now (lambda () 0)
               :sleep (lambda (ms signal) (push (list ms signal) slept)))
      (is (= 100 (first (first slept))))
      (is (eq signal (second (first slept)))))
    (dolist (bad (list -1 -1.5 "10" nil))
      (signals error (op-core "clock.sleep" (list "ms" bad) (op-context) nil
                              (make-instance 'state-store)
                              (lambda (binding) (declare (ignore binding)) "s")
                              :now (lambda () 0))))))

(test an-unserved-op-is-refused-by-name
  (let ((condition (handler-case
                       (progn (op-core "mystery.op" '() (op-context) nil
                                       (make-instance 'state-store)
                                       (lambda (binding) (declare (ignore binding)) "s")
                                       :now (lambda () 0))
                              nil)
                     (error (condition) condition))))
    (is (not (null condition)))
    (is (search "no implementation for mystery.op" (princ-to-string condition)))))

;;; ---------------------------------------------------------------------------
;;; Loading a mod's registrations
;;; ---------------------------------------------------------------------------

(defun mod-spec (&rest fields)
  (append fields
          (list :name "hello"
                :user-config (list "mode" "fast"))))

(test register-mod-collects-the-hooks-a-mod-registers
  (let* ((spec (mod-spec :register
                         (lambda (on options)
                           (declare (ignore options))
                           (funcall on "session.start" (lambda (api event) (declare (ignore api event)) nil)))))
         (definition (mod-definition spec)))
    (multiple-value-bind (mod hooks) (register-mod definition 3)
      (is (equal "hello" (loaded-mod-name mod)))
      (is (= 3 (loaded-mod-order mod)))
      (is (equal '("session.start") (mapcar #'registered-hook-event hooks)))
      ;; The register received the mod's own options.
      (is (equal '("mode" "fast") (loaded-mod-options mod))))))

(test register-mod-refuses-a-name-register-threw-or-a-duplicate
  (let ((bad (mod-definition (mod-spec :register (lambda (on options)
                                                   (declare (ignore on options))
                                                   (error "boom"))))))
    (let ((condition (handler-case (progn (register-mod bad 0) nil)
                       (error (condition) condition))))
      (is (search "hello: hooks module did not load: register threw boom"
                  (princ-to-string condition)))))
  (multiple-value-bind (on hooks-of) (create-on (make-loaded-mod :name "m" :order 0))
    (declare (ignore hooks-of))
    (funcall on "session.start" (lambda (api event) (declare (ignore api event)) nil))
    ;; The same event without a matcher may be registered once only.
    (signals error (funcall on "session.start" (lambda (api event) (declare (ignore api event)) nil)))
    ;; With a matcher it may repeat.
    (is (not (null (funcall on "tool.call" (list "tool_name" "bash")
                            (lambda (api event) (declare (ignore api event)) nil)))))
    ;; An unknown event name is refused, and a non-function handler too.
    (signals error (funcall on "not.an.event" (lambda (api event) (declare (ignore api event)) nil)))
    (signals error (funcall on "session.end" "not a function"))))

;;; ---------------------------------------------------------------------------
;;; The engine's orchestration
;;; ---------------------------------------------------------------------------

(defun simple-mod (name &rest fields)
  "A mod named NAME whose register is FIELDS' `:register' or a no-op."
  (append fields
          (list :name name
                :register (or (getf fields :register)
                              (lambda (on options)
                                (declare (ignore on options))
                                nil)))))

(test engine-add-loads-mods-in-chain-order-and-refuses-a-duplicate
  (let ((engine (make-mods-engine)))
    (engine-add engine (mod-definition (simple-mod "first")))
    (engine-add engine (mod-definition (simple-mod "second")))
    (is (equal '("first" "second")
               (mapcar #'loaded-mod-name (hook-registry-list (mods-engine-registry engine)))))
    (signals error (engine-add engine (mod-definition (simple-mod "first"))))
    (is (engine-remove engine "first"))
    (is (not (engine-remove engine "first")))))

(test engine-raise-runs-the-hook-chain-outside-in
  (let* ((order '())
         (engine (make-mods-engine)))
    (engine-add engine
                (mod-definition
                 (simple-mod "outer"
                             :register (lambda (on options)
                                         (declare (ignore options))
                                         (funcall on "session.start"
                                                  (lambda (api event next)
                                                    (declare (ignore api event))
                                                    (push "outer-in" order)
                                                    (prog1 (funcall next)
                                                      (push "outer-out" order))))))))
    (engine-add engine
                (mod-definition
                 (simple-mod "inner"
                             :register (lambda (on options)
                                         (declare (ignore options))
                                         (funcall on "session.start"
                                                  (lambda (api event next)
                                                    (declare (ignore api event))
                                                    (push "inner-in" order)
                                                    (prog1 (funcall next)
                                                      (push "inner-out" order))))))))
    (let ((result (engine-raise engine "session.start" '() (lambda (input) (declare (ignore input)) "core"))))
      (is (equal "core" result))
      ;; Entered outside-in, left inside-out; the list is newest-first.
      (is (equal '("outer-out" "inner-out" "inner-in" "outer-in") order)))))

(test engine-raise-lets-the-first-hook-answer-and-stop
  (let ((engine (make-mods-engine)))
    (engine-add engine
                (mod-definition
                 (simple-mod "only"
                             :register (lambda (on options)
                                         (declare (ignore options))
                                         (funcall on "session.start"
                                                  (lambda (api event next)
                                                    (declare (ignore api event next))
                                                    "from the hook"))))))
    (is (equal "from the hook"
               (engine-raise engine "session.start" '() (lambda (input) (declare (ignore input)) "core"))))))

(test engine-invoke-bends-a-dollar-call-back-into-its-event
  (let* ((engine (make-mods-engine :ops (lambda (op)
                                          (when (equal op "store.get")
                                            (lambda (input context)
                                              (declare (ignore context))
                                              (format nil "read ~a" (json-object-field input "key")))))))
         (mod (engine-add engine (mod-definition (simple-mod "caller")))))
    (is (equal "read k1"
               (engine-invoke engine mod "store.get" (list "key" "k1") '() nil)))
    ;; A deployment that answers `{ deny }' fails the call with the reason.
    (let ((denying (make-mods-engine :ops (lambda (op)
                                            (when (equal op "store.set")
                                              (lambda (input context)
                                                (declare (ignore input context))
                                                (op-denied "read-only store")))))))
      (let ((mod (engine-add denying (mod-definition (simple-mod "caller")))))
        (signals error (engine-invoke denying mod "store.set" (list "key" "k") '() nil))))))

(test engine-forget-session-clears-state-and-closes-timers
  (let* ((engine (make-mods-engine))
         (mod (engine-add engine (mod-definition (simple-mod "keeper")))))
    (state-write (mods-engine-state engine) "s1" "p" "k" 42)
    (let ((timers (timers-of engine mod "s1")))
      (timer-set-after timers 10 (lambda () nil)))
    ;; Another session's state and timers survive.
    (state-write (mods-engine-state engine) "s2" "p" "k" 7)
    (timer-set-after (timers-of engine mod "s2") 10 (lambda () nil))
    (engine-forget-session engine "s1")
    (is (null (nth-value 0 (state-read (mods-engine-state engine) "s1" "p" "k"))))
    (is (= 7 (state-read (mods-engine-state engine) "s2" "p" "k")))
    (is (= 1 (hash-table-count (mods-engine-timer-sets engine))))))

;;; ---------------------------------------------------------------------------
;;; Mounting a surface
;;; ---------------------------------------------------------------------------

(test a-mounted-surface-draws-through-the-ui-render-hooks
  (let* ((engine (make-mods-engine))
         (clicks 0))
    (engine-add engine
                (mod-definition
                 (simple-mod "drawer"
                             :register (lambda (on options)
                                         (declare (ignore options))
                                         (funcall on "ui.render"
                                                  (lambda (api event next)
                                                    (declare (ignore api event next))
                                                    (box (list "children"
                                                               (vector (text (list "children" (vector "hello")))
                                                                       (button (list "label" "Click"
                                                                                     "onPress"
                                                                                     (lambda () (incf clicks)))))))))))))
    (let ((mounted (ui-mount engine :component "AbovePrompt")))
      ;; One box draws its children's text with nothing between them.
      (is (equal "helloClick" (mounted-surface-text mounted)))
      ;; The drawn text is what a reader sees; the button carries its callback.
      (let ((button (mounted-surface-find mounted (list :type "Button"))))
        (is (not (null button)))
        (is (equal "Click" (json-object-field (ui-element-props button) "label")))
        (ui-element-press button)
        (is (= 1 clicks)))
      ;; Reading again renders afresh.
      (is (equal "helloClick" (mounted-surface-text mounted))))))

(test a-broken-render-is-reported-and-reads-as-nothing
  (let* ((reports '())
         (engine (make-mods-engine :report (lambda (line) (push line reports)))))
    (engine-add engine
                (mod-definition
                 (simple-mod "broken"
                             :register (lambda (on options)
                                         (declare (ignore options))
                                         (funcall on "ui.render"
                                                  (lambda (api event next)
                                                    (declare (ignore api event next))
                                                    (box (list "children"
                                                               (vector "a string is fine"
                                                                       42
                                                                       (list :not-an-element))))))))))
    (let ((mounted (ui-mount engine)))
      (is (equal "" (mounted-surface-text mounted)))
      (is (null (mounted-surface-find-all mounted '())))
      (is (some (lambda (line) (search "does not validate" line)) reports)))))

(test a-surface-that-draws-nothing-reads-as-empty
  (let* ((engine (make-mods-engine)))
    (engine-add engine (mod-definition (simple-mod "quiet")))
    (let ((mounted (ui-mount engine)))
      (is (equal "" (mounted-surface-text mounted)))
      (is (null (mounted-surface-find mounted (list :type "Text")))))))

;;; ---------------------------------------------------------------------------
;;; The test kit
;;; ---------------------------------------------------------------------------

(test a-kit-loads-mods-and-raises-through-their-hooks
  (let ((seen '()))
    (let* ((definition
             (mod-definition
              (simple-mod "watcher"
                          :register (lambda (on options)
                                      (declare (ignore options))
                                      (funcall on "session.start"
                                               (lambda (api event next)
                                                 (declare (ignore api))
                                                 (push (json-object-field event "cwd") seen)
                                                 (funcall next)))))))
           (kit (make-test-kit :mods (list definition))))
      (is (equal '("watcher") (mapcar #'loaded-mod-name (kit-mods kit))))
      ;; Without a stub, the kit's default answers the event.
      (is (equal "/work" (json-object-field (kit-raise kit "session.start" (list "cwd" "/work"))
                                            "cwd")))
      (is (equal '("/work") seen))
      ;; A stub answers instead of the default.
      (kit-on kit "session.start" (lambda (api input)
                                    (declare (ignore api input))
                                    (list "cwd" "/stub")))
      (is (equal "/stub"
                 (json-object-field (kit-raise kit "session.start" (list "cwd" "/work")) "cwd")))
      (kit-dispose kit)
      (is (null (kit-mods kit))))))

(test an-unhandled-event-name-is-refused
  (let ((kit (make-test-kit)))
    (let ((condition (handler-case (progn (kit-raise kit "mystery.event" '()) nil)
                       (error (condition) condition))))
      (is (search "no implementation for mystery.event" (princ-to-string condition))))))

(test mock-helpers-answer-their-namespaces
  (let* ((kit (make-test-kit))
         (saved (mock-store kit '("count" 1))))
    (is (= 1 (kit-invoke kit "store.get" (list "key" "count"))))
    (kit-invoke kit "store.set" (list "key" "count" "value" 2))
    (is (= 2 (gethash "count" saved)))
    (is (equal '("count") (coerce (kit-invoke kit "store.keys" '()) 'list)))
    (kit-invoke kit "store.delete" (list "key" "count"))
    (is (null (gethash "count" saved))))
  (let* ((kit (make-test-kit))
         (env (mock-env kit '("MODE" "fast"))))
    (is (equal "fast" (kit-invoke kit "env.get" (list "name" "MODE"))))
    (kit-invoke kit "env.set" (list "name" "MODE" "value" "slow"))
    (is (equal "slow" (gethash "MODE" env))))
  (let* ((kit (make-test-kit))
         (clock (mock-clock kit 100)))
    (is (= 100 (kit-invoke kit "clock.now" '())))
    (kit-invoke kit "clock.sleep" (list "ms" 25))
    (is (= 125 (car (getf clock :now))))
    (funcall (getf clock :advance) 5)
    (is (= 130 (car (getf clock :now))))))

(test kit-reports-collects-the-engines-diagnostics
  (let* ((kit (make-test-kit
               :mods (list (mod-definition
                            (simple-mod "throws"
                                        :register (lambda (on options)
                                                    (declare (ignore options))
                                                    (funcall on "session.start"
                                                             (lambda (api event next)
                                                               (declare (ignore api event next))
                                                               (error "hook exploded"))))))))))
    (kit-raise kit "session.start" (list "cwd" "/w"))
    (is (some (lambda (line) (search "session.start hook skipped: threw hook exploded" line))
              (kit-reports kit)))))

;;; ---------------------------------------------------------------------------
;;; The service a composition mounts
;;; ---------------------------------------------------------------------------

(defun mounted-service (&optional config)
  "A context with the mods service mounted, answering the context."
  (let* ((ctx (cordis:make-context))
         ;; By its registered name, so the plugin spec's config validator runs.
         (fiber (cordis:context-plugin ctx 'claude-code-mods-service config)))
    ;; Activation is deferred, so a case that means to observe a refusal has to
    ;; let the fiber start.
    (cordis:fiber-await fiber)
    ctx))

(test the-mods-service-adds-a-mod-and-answers-its-disposer
  (let* ((ctx (mounted-service))
         (service (cordis:context-get ctx +claude-code-mods-service-name+))
         (disposer (claude-code-mods-add service (mod-definition (simple-mod "one")))))
    (is (equal '("one") (mapcar #'loaded-mod-name (mods-service-list service))))
    (funcall disposer)
    (is (null (mods-service-list service)))))

(test an-unserved-event-is-reported-on-load
  (let* ((ctx (mounted-service))
         (service (cordis:context-get ctx +claude-code-mods-service-name+))
         (lines '()))
    (setf (mods-engine-report (mods-service-engine service))
          (lambda (line) (push line lines)))
    (claude-code-mods-add service
                          (mod-definition
                           (simple-mod "odd"
                                       :register (lambda (on options)
                                                   (declare (ignore options))
                                                   (funcall on "ui.press"
                                                            (lambda (api event next)
                                                              (declare (ignore api event next))
                                                              nil))))))
    (is (= 1 (length lines)))
    (is (search "claude-code-mods: odd: on(\"ui.press\") registered, but this host never raises that event"
                (first lines)))))

(test the-service-config-is-validated
  (signals error (mounted-service (list "hookTimeoutMs" 0)))
  (signals error (mounted-service (list "catchTimeoutMs" -1)))
  (signals error (mounted-service (list "bandColumns" 0)))
  (signals error (mounted-service (list "bandRows" 1.5)))
  (let* ((ctx (mounted-service (list "hookTimeoutMs" 2500)))
         (service (cordis:context-get ctx +claude-code-mods-service-name+)))
    ;; The engine runs with the configured budget.
    (is (= 2500 (eikonal.harness.experimental.claude-code-mods::mods-engine-budget-ms
                 (eikonal.harness.experimental.claude-code-mods:mods-service-engine service))))))

(test removing-through-the-service-answers-whether-a-mod-was-loaded
  (let* ((ctx (mounted-service))
         (service (cordis:context-get ctx +claude-code-mods-service-name+)))
    (claude-code-mods-add service (mod-definition (simple-mod "gone")))
    (is (mods-service-remove service "gone"))
    (is (not (mods-service-remove service "gone")))))

;;; ---------------------------------------------------------------------------
;;; The `$` ops served from the agent and the process
;;; ---------------------------------------------------------------------------

(defun ops-agent (id &key (cwd "/work") (model "mock"))
  "One live agent whose session header carries CWD, for the session ops."
  (make-instance 'eikonal.harness.core.agent:agent
                 :id id
                 :session (eikonal.harness.core.session:session-create
                           id :header (list :version 4 :id id
                                                     :created-at 1700000000000
                                                     :is-seeded nil
                                                     :cwd cwd))
                 :options (list :provider "mock" :model model)
                 :inbox nil :ctx nil))

(defun call-op (table op input &optional context)
  (let ((handler (funcall table op)))
    (unless handler
      (error "no handler for ~a" op))
    (funcall handler input (or context '()))))

(test the-session-ops-answer-the-calling-agents-facts
  (let* ((table (host-session-ops '()))
         (agent (ops-agent "s1" :model "deepseek"))
         (context (list :binding (list :agent agent))))
    (is (equal "s1" (call-op table "session.id" '() context)))
    (is (equal "/work" (call-op table "session.cwd" '() context)))
    (is (equal "/work" (call-op table "session.root" '() context)))
    (is (equal "deepseek" (call-op table "session.model" '() context)))
    (is (= 0 (call-op table "session.turns" '() context)))
    (is (equal "claude-code-mods/0.1" (json-object-field (call-op table "session.version" '() context)
                                                         "version")))
    (let ((usage (call-op table "session.usage" '() context)))
      (is (= 1700000000000 (json-object-field usage "startedAt")))
      (is (= 0 (json-object-field (json-object-field usage "context") "window"))))
    ;; Messages start empty for a fresh session.
    (is (= 0 (length (call-op table "session.messages" '() context))))))

(test a-session-op-without-an-agent-is-refused-by-name
  (let* ((table (host-session-ops '())))
    (dolist (op '("session.id" "session.cwd" "session.usage"))
      (let ((condition (handler-case (progn (call-op table op '()) nil)
                         (error (condition) condition))))
        (is (search op (princ-to-string condition))
            (format nil "~a should name itself" op))))))

(test the-environment-ops-read-and-write-this-process
  (let* ((table (host-session-ops '())))
    (call-op table "env.set" (list "name" "DSH_TEST_MODS_VAR" "value" "one"))
    (is (equal "one" (call-op table "env.get" (list "name" "DSH_TEST_MODS_VAR"))))
    (call-op table "env.set" (list "name" "DSH_TEST_MODS_VAR" "value" nil))
    (is (equal "" (or (call-op table "env.get" (list "name" "DSH_TEST_MODS_VAR")) "")))
    (signals error (call-op table "env.get" (list "name" 3)))))

;;; ---------------------------------------------------------------------------
;;; The `$` store ops
;;;

(defclass fake-store-table ()
  ((records :initform (make-hash-table :test #'equal) :accessor fake-store-table-records)))

(defclass fake-store-domain ()
  ((table :initform (make-instance 'fake-store-table) :accessor fake-store-domain-table)))

(defmethod eikonal.harness.storage.storage-domain:domain-table ((domain fake-store-domain) name)
  (declare (ignore name))
  (fake-store-domain-table domain))

(defmethod eikonal.harness.storage.storage-domain:kv-table-get ((table fake-store-table) key)
  (values (gethash key (fake-store-table-records table)) t))

(defmethod eikonal.harness.storage.storage-domain:kv-table-put ((table fake-store-table) key value)
  (setf (gethash key (fake-store-table-records table)) value)
  nil)

(defun store-facility ()
  "A thunk answering a fresh fake store domain, the shape HOST-STORE-OPS accepts."
  (lambda () (make-instance 'fake-store-domain)))

(test the-store-keeps-one-object-per-plugin
  (let* ((ops (host-store-ops (store-facility)))
         (mod (make-loaded-mod :name "alpha" :order 0))
         (context (list :mod mod)))
    (is (null (call-op ops "store.get" (list "key" "count") context)))
    (call-op ops "store.set" (list "key" "count" "value" 1) context)
    (is (= 1 (call-op ops "store.get" (list "key" "count") context)))
    (call-op ops "store.set" (list "key" "mode" "value" "fast") context)
    (is (equal '("count" "mode") (coerce (call-op ops "store.keys" '() context) 'list)))
    (call-op ops "store.delete" (list "key" "count") context)
    (is (null (call-op ops "store.get" (list "key" "count") context)))
    ;; Another plugin's keys are its own.
    (let ((other (list :mod (make-loaded-mod :name "beta" :order 1))))
      (is (null (call-op ops "store.get" (list "key" "mode") other))))))

(test the-store-refuses-a-key-that-is-not-a-string-and-a-record-too-large
  (let* ((ops (host-store-ops (store-facility)))
         (context (list :mod (make-loaded-mod :name "alpha" :order 0))))
    (signals error (call-op ops "store.set" (list "key" 3 "value" 1) context))
    ;; A value that pushes the encoded record past the ceiling is refused.
    (let ((big (make-string (+ (* 4 1024 1024) 16) :initial-element #\x)))
      (signals error (call-op ops "store.set" (list "key" "big" "value" big) context)))))

;;; ---------------------------------------------------------------------------
;;; The `$` fs ops
;;;

(defun fs-fixture ()
  "A scratch directory with a local filesystem over it, answering both."
  (let* ((root (merge-pathnames (format nil "dsh-mods-fs-~a/" (random 1000000))
                                (uiop:temporary-directory)))
         (ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'eikonal.harness.fs.fs-local:local-file-system
                                       (list :cwd (namestring root)))))
    (declare (ignore fiber))
    (ensure-directories-exist root)
    (values (cordis:context-get ctx eikonal.harness.fs.fs:+fs-service-name+) root)))

(defun fs-context (&optional (cwd nil))
  (list :binding (list :agent nil) :signal nil :cwd cwd))

(test the-fs-ops-read-write-and-list-through-the-seam
  (multiple-value-bind (filesystem root) (fs-fixture)
    (let* ((ops (host-fs-ops filesystem (lambda (agent) (declare (ignore agent)) (namestring root))))
           (context (list :binding '() :signal nil)))
      ;; write then read
      (call-op ops "fs.write" (list "path" "hello.txt" "text" "hi there") context)
      (is (equal "hi there" (call-op ops "fs.read" (list "path" "hello.txt") context)))
      ;; exists and stat
      (is (eq t (call-op ops "fs.exists" (list "path" "hello.txt") context)))
      (is (null (call-op ops "fs.exists" (list "path" "missing.txt") context)))
      (let ((stat (call-op ops "fs.stat" (list "path" "hello.txt") context)))
        (is (equal "file" (json-object-field stat "kind")))
        (is (= 8 (json-object-field stat "size"))))
      ;; list reports names and kinds
      (let ((entries (call-op ops "fs.list" (list "path" ".") context)))
        (is (some (lambda (entry) (equal "hello.txt" (json-object-field entry "name")))
                  (coerce entries 'list))))
      ;; a missing path is the original's refusal
      (let ((condition (handler-case (progn (call-op ops "fs.read" (list "path" "nope.txt") context) nil)
                         (error (condition) condition))))
        (is (not (null condition)))))))

(test the-fs-write-refuses-an-oversized-body-and-a-non-string-path
  (multiple-value-bind (filesystem root) (fs-fixture)
    (let* ((ops (host-fs-ops filesystem (lambda (agent) (declare (ignore agent)) (namestring root))))
           (context (list :binding '() :signal nil))
           (big (make-string (+ (* 4 1024 1024) 1) :initial-element #\x)))
      (signals error (call-op ops "fs.write" (list "path" "big.txt" "text" big) context))
      (signals error (call-op ops "fs.write" (list "path" 3 "text" "x") context)))))

;;; ---------------------------------------------------------------------------
;;; The `$` http op
;;;

(test http-fetch-maps-the-request-and-the-response
  (let* ((seen '())
         (ops (host-http-ops
               :fetch (lambda (request)
                        (push request seen)
                        (list :status 404
                              :headers (list (cons "content-type" "text/plain")
                                             (cons "x-trace" "abc"))
                              :body "not here"))))
         (result (call-op ops "http.fetch"
                          (list "url" "https://example.com/x"
                                "init" (list "method" "POST"
                                             "headers" (list "accept" "text/plain")
                                             "body" "payload"
                                             "timeoutMs" 5000))
                          '())))
    ;; The request reached the transport with the method as a keyword, the header
    ;; alist, the body, the byte ceiling, and the idle bound in seconds.
    (let ((request (first seen)))
      (is (equal "https://example.com/x" (getf request :url)))
      (is (eq :post (getf request :method)))
      (is (equal "payload" (getf request :body)))
      (is (= +http-max-bytes+ (getf request :max-bytes)))
      (is (= 5 (getf request :idle-timeout-seconds)))
      (is (equal '(("accept" . "text/plain")) (getf request :headers))))
    ;; The answer carries the status, the ok flag, the header object, and the text.
    (is (= 404 (json-object-field result "status")))
    (is (not (json-object-field result "ok")))
    (is (equal "not here" (json-object-field result "text")))
    (is (equal "text/plain" (json-object-field (json-object-field result "headers") "content-type")))))

(test http-fetch-refuses-a-missing-url
  (let ((ops (host-http-ops :fetch (lambda (request) (declare (ignore request)) (list :status 200)))))
    (signals error (call-op ops "http.fetch" (list "url" 3) '()))))

;;; ---------------------------------------------------------------------------
;;; The `$` process op
;;;

(defclass fake-subprocess-handle (eikonal.harness.subprocess.subprocess:subprocess-handle)
  ((outcome :initarg :outcome :reader fake-outcome)
   (stdout-text :initarg :stdout-text :initform "" :reader fake-stdout-text)
   (stderr-text :initarg :stderr-text :initform "" :reader fake-stderr-text)))

(defmethod eikonal.harness.subprocess.subprocess:subprocess-handle-done ((handle fake-subprocess-handle))
  (fake-outcome handle))

(defclass fake-output-reader ()
  ((text :initarg :text :initform "" :reader fake-reader-text)))

(defmethod eikonal.harness.subprocess.subprocess:subprocess-output-reader-read-from
    ((reader fake-output-reader) from)
  (declare (ignore from))
  (list :text (fake-reader-text reader) :next-offset (length (fake-reader-text reader)) :lossy nil))

(defun fake-spawner (seen &key (exit-code 0) (signal nil) (stdout "") (stderr ""))
  "A spawner that records each spec into SEEN, a one-element cons."
  (lambda (spec)
    (push spec (car seen))
    (make-instance 'fake-subprocess-handle
                   :outcome (list :exit-code exit-code :signal signal)
                   :stdout-text stdout :stderr-text stderr
                   :collected (list :stdout (make-instance 'fake-output-reader :text stdout)
                                    :stderr (make-instance 'fake-output-reader :text stderr)))))

(test process-run-collects-both-outputs-and-names-the-exit-code
  (let* ((seen (list nil))
         (ops (host-process-ops (fake-spawner seen :exit-code 3 :stdout "out" :stderr "err")
                                (lambda (agent) (declare (ignore agent)) "/work")))
         (result (call-op ops "process.run"
                          (list "argv" (vector "echo" "hi")
                                "init" (list "cwd" "/tmp" "timeoutMs" 2000
                                             "env" (list "MODE" "fast")))
                          '())))
    (let ((spec (first (car seen))))
      (is (equalp #("echo" "hi") (getf spec :argv)))
      (is (equal "/tmp" (getf spec :cwd)))
      (is (= 1000 (getf spec :grace-ms)))
      (is (equal '(("MODE" . "fast")) (getf spec :env)))
      ;; Both outputs are collected with the byte ceiling.
      (is (equal (list :max-bytes +process-output-max-bytes+)
                 (getf (getf spec :stdio) :stdout))))
    (is (= 3 (json-object-field result "exitCode")))
    (is (equal "out" (json-object-field result "stdout")))
    (is (equal "err" (json-object-field result "stderr")))))

(test process-run-refuses-an-empty-argv
  (let ((ops (host-process-ops (fake-spawner (list nil)) (lambda (agent) (declare (ignore agent)) "/work"))))
    (signals error (call-op ops "process.run" (list "argv" (vector)) '()))
    (signals error (call-op ops "process.run" (list "argv" (vector "ok" 3)) '()))))

;;; ---------------------------------------------------------------------------
;;; The `$` tool ops
;;;

(defun tool-registry-fixture ()
  "A tool registry with one `echo' tool, and the plugin context that registered it."
  (let* ((ctx (cordis:make-context)))
    ;; The tool registry injects the prompt registry, so it is mounted first.
    (cordis:fiber-await (cordis:context-plugin ctx 'eikonal.harness.core.system-prompt:system-prompt))
    (cordis:fiber-await (cordis:context-plugin ctx 'eikonal.harness.core.tools:tool-runtime))
    (let ((registry (cordis:context-get ctx eikonal.harness.core.tools:+tool-runtime-service-name+)))
      (eikonal.harness.core.tools:tool-runtime-register
       registry ctx
       (eikonal.harness.core.tools:define-tool
        (list :name "echo"
              :description "echo arguments"
              :parameters (list "text" (list "type" "string"))
              :output (list :schema (list "type" "string")
                            :render (lambda (args value)
                                      (declare (ignore args))
                                      (vector (list :type :text :text value))))
              :execute (lambda (args exec)
                         (declare (ignore exec))
                         (or (eikonal.harness.util.json:json-object-field args "text") "")))))
      (values registry ctx))))

(test the-tool-list-reports-the-model-facing-schemas
  (multiple-value-bind (registry ctx) (tool-registry-fixture)
    (let* ((ops (host-tool-ops registry (create-tool-name-aliases)))
           (entries (call-op ops "tool.list" '() '())))
      (declare (ignore ctx))
      (is (some (lambda (entry) (equal "echo" (json-object-field entry "name")))
                (coerce entries 'list)))
      (is (some (lambda (entry) (equal "echo arguments" (json-object-field entry "description")))
                (coerce entries 'list))))))

(test the-tool-call-runs-one-tool-and-answers-its-text
  (multiple-value-bind (registry ctx) (tool-registry-fixture)
    (declare (ignore ctx))
    (let* ((ops (host-tool-ops registry (create-tool-name-aliases)))
           (result (call-op ops "tool.call" (list "tool" "echo" "text" "hi") '())))
      (is (equal "hi" (json-object-field result "result")))
      (is (null (json-object-field result "isError"))))))

(test the-tool-call-refuses-a-name-the-registry-does-not-know
  (multiple-value-bind (registry ctx) (tool-registry-fixture)
    (declare (ignore ctx))
    (let* ((ops (host-tool-ops registry (create-tool-name-aliases))))
      ;; An unknown name is the registry's own UNKNOWN_TOOL outcome, projected as a
      ;; failed tool result rather than an exception.
      (let ((result (call-op ops "tool.call" (list "tool" "missing") '())))
        (is (eq t (json-object-field result "isError")))))))

;;; ---------------------------------------------------------------------------
;;; The `$` prompt and command ops
;;;

(defclass recording-agent (eikonal.harness.core.agent:agent)
  ((followed :initform '() :accessor recording-agent-followed)))

(defmethod eikonal.harness.core.agent:agent-followup ((agent recording-agent) message)
  (push message (recording-agent-followed agent))
  nil)

(defun prompt-context (&optional (mod-name "greeter"))
  (list :binding (list :agent (make-instance 'recording-agent
                                             :id "a" :session (eikonal.harness.core.session:session-create "a")
                                             :inbox nil :ctx nil))
        :mod (make-loaded-mod :name mod-name :order 0)))

(test prompt-submit-frames-a-mod-message-and-hands-it-to-the-agent
  (let* ((ops (host-prompt-ops))
         (context (prompt-context "greeter"))
         (agent (getf (getf context :binding) :agent)))
    (let ((answer (call-op ops "prompt.submit" (list "text" "please check") context)))
      (is (equal (format nil "Message from the \"greeter\" mod:~%please check")
                 (json-object-field answer "text"))))
    (is (= 1 (length (recording-agent-followed agent))))
    ;; `asUser' submits the body unchanged.
    (let ((answer (call-op ops "prompt.submit" (list "text" "hello" "asUser" t) context)))
      (is (equal "hello" (json-object-field answer "text"))))))

(test prompt-submit-refuses-a-non-string-body
  (let ((ops (host-prompt-ops)))
    (signals error (call-op ops "prompt.submit" (list "text" 3) (prompt-context)))))

(test command-list-without-a-runtime-is-empty-and-run-refuses
  (let ((ops (host-command-ops nil)))
    (is (= 0 (length (call-op ops "command.list" '() (prompt-context)))))
    (signals error (call-op ops "command.run" (list "command" "deploy") (prompt-context)))))

;;; ---------------------------------------------------------------------------
;;; The `$` ui ops
;;;

(test ui-open-redraws-and-answers-an-unplaced-pane
  (let* ((redrawn '())
         (ops (host-ui-ops :redraw (lambda (agent) (push agent redrawn))))
         (context (prompt-context)))
    (let ((answer (call-op ops "ui.open" (list "id" "panel-1") context)))
      (is (equal "panel-1" (json-object-field answer "id")))
      (is (null (json-object-field answer "isPlaced")))
      (is (search "this host places no panes" (json-object-field answer "reason"))))
    (is (= 1 (length redrawn)))
    ;; Closing redraws too, and no panes are ever listed.
    (call-op ops "ui.close" (list "id" "panel-1") context)
    (is (= 2 (length redrawn)))
    (is (= 0 (length (call-op ops "ui.panes" '() context))))))

(test ui-ask-builds-one-question-and-answers-the-selection
  (let* ((seen '())
         (ops (host-ui-ops
               :ask (lambda (request)
                      (push request seen)
                      (list :answers (vector (list :id "answer"
                                                   :selected (vector "yes" "no")))))))
         (context (prompt-context)))
    (let ((answer (call-op ops "ui.ask" (list "question" "Proceed?"
                                              "header" "Confirm"
                                              "options" (vector "yes" "no")
                                              "multiSelect" t)
                           context)))
      (is (equal "yes, no" answer)))
    (let* ((request (first seen))
           (question (aref (getf request :questions) 0)))
      (is (equal "answer" (getf question :id)))
      (is (equal "Proceed?" (getf question :question)))
      (is (equal "Confirm" (getf question :header)))
      (is (eq t (getf question :multi-select)))
      (is (= 2 (length (getf question :options))))))
  ;; A custom answer wins over the selection.
  (let* ((ops (host-ui-ops
               :ask (lambda (request)
                      (declare (ignore request))
                      (list :answers (vector (list :id "answer"
                                                   :selected (vector)
                                                   :custom "typed"))))))
         (context (prompt-context)))
    (is (equal "typed" (call-op ops "ui.ask" (list "question" "Why?") context))))
  ;; No user-questions service is the original's refusal.
  (let ((ops (host-ui-ops)))
    (signals error (call-op ops "ui.ask" (list "question" "Why?") (prompt-context)))))

;;; ---------------------------------------------------------------------------
;;; The session bridge
;;;

(test the-bridge-raises-session-start-on-creation-and-end-on-disposal
  (let* ((ctx (cordis:make-context))
         (engine (make-mods-engine))
         (seen '())
         (agent (make-instance 'recording-agent
                               :id "s1"
                               :session (eikonal.harness.core.session:session-create
                                         "s1" :header (list :version 4 :id "s1"
                                                            :created-at 0 :is-seeded nil
                                                            :cwd "/work"))
                               :inbox nil :ctx nil)))
    (engine-add engine
                (mod-definition
                 (simple-mod "watcher"
                             :register (lambda (on options)
                                         (declare (ignore options))
                                         (funcall on "session.start"
                                                  (lambda (api event next)
                                                    (declare (ignore api next))
                                                    (push (list :start (json-object-field event "cwd")) seen)
                                                    nil))
                                         (funcall on "session.end"
                                                  (lambda (api event next)
                                                    (declare (ignore api next))
                                                    (push (list :end (json-object-field event "sessionId")) seen)
                                                    nil))))))
    (let ((disposers (install-mods-bridge engine ctx)))
      ;; Creation fires session.start with the header's directory.
      (cordis:context-emit ctx 'agent/created (list :agent agent))
      (is (equal '((:start "/work")) seen))
      ;; State written before disposal is forgotten with the session.
      (state-write (mods-engine-state engine) "s1" "p" "k" 42)
      (cordis:context-emit ctx 'agent/disposed (list :agent agent))
      (is (equal '((:end "s1") (:start "/work")) seen))
      (is (null (nth-value 0 (state-read (mods-engine-state engine) "s1" "p" "k"))))
      (dolist (dispose disposers) (funcall dispose)))))

;;; ---------------------------------------------------------------------------
;;; The prompt and turn bridge
;;;

(defun user-message (id text &optional (kind :user))
  (list :id id :role :user :source (list :kind kind)
        :content (vector (list :type :text :text text))))

(defun bridge-agent (id)
  (make-instance 'recording-agent
                 :id id :session (eikonal.harness.core.session:session-create id)
                 :inbox nil :ctx nil))

(test prompt-messages-keeps-only-the-humans-own
  (let* ((mine (user-message "u1" "hello"))
         (injected (user-message "i1" "context" :plugin)))
    (is (equal (list "u1") (mapcar (lambda (m) (getf m :id))
                                   (prompt-messages (list mine injected)))))))

(test rewrite-prompt-text-places-one-copy-and-keeps-non-text-blocks
  (let* ((image (list :type :image :attachment "a1"))
         (message (list :id "u1" :role :user :source (list :kind :user)
                        :content (vector image (list :type :text :text "old")
                                         (list :type :text :text "more"))))
         (rewritten (first (rewrite-prompt-text (list message) "new"))))
    (is (equal "new"
               (block-field (aref (getf rewritten :content) 1) "text")))
    (is (eq :image (getf (aref (getf rewritten :content) 0) :type)))
    ;; Only one text block survives.
    (is (= 2 (length (getf rewritten :content)))))
  ;; A prompt with no text block gains the rewritten text.
  (let* ((only-image (list :id "u2" :role :user :source (list :kind :user)
                           :content (vector (list :type :image :attachment "a1"))))
         (rewritten (first (rewrite-prompt-text (list only-image) "added"))))
    (is (equal "added" (block-field (aref (getf rewritten :content) 1) "text")))))

(test accept-prompt-submit-keeps-only-declared-fields
  (is (equal '(:drop "no") (accept-prompt-submit (list "drop" "no") "orig")))
  ;; Non-string context lines are dropped; the stated text replaces the original.
  (is (equal '(:text "changed" :context ("line"))
             (accept-prompt-submit (list "text" "changed" "context" (vector 1 "line"))
                                   "orig")))
  (is (equal '(:text "orig") (accept-prompt-submit (list) "orig"))))

(test the-turn-bridge-submits-and-rewrites-the-prompt-in-place
  (let* ((ctx (cordis:make-context))
         (engine (make-mods-engine))
         (state (make-bridge-turn-state))
         (agent (bridge-agent "s1")))
    (engine-add engine
                (mod-definition
                 (simple-mod "reword"
                             :register (lambda (on options)
                                         (declare (ignore options))
                                         (funcall on "prompt.submit"
                                                  (lambda (api event next)
                                                    (declare (ignore api next))
                                                    (list "text" "rewritten"
                                                          "context" (vector "extra"))))))))
    (let* ((listener (bridge-turn-ops engine state))
           (messages (vector (user-message "u1" "original")))
           (decision (funcall listener
                              (list :agent agent :messages messages :turn 1 :step 0 :signal nil)
                              (lambda () (list :kind :enter :messages messages)))))
      (is (eq :enter (getf decision :kind)))
      (let* ((edited (getf decision :messages))
             (message (aref edited 0)))
        ;; The rewritten text and the attached context replaced the human's message.
        (is (equal "rewritten" (block-field (aref (getf message :content) 0) "text")))
        (is (equal "extra" (block-field (aref (getf message :content) 1) "text")))))
    ;; The second step of the same turn raises no second turn.start; a new turn does.
    (let ((seen '()))
      (let ((listener2 (bridge-turn-ops
                        engine state
                        :text-of (lambda (content)
                                   (push (block-field (aref content 0) "text") seen)
                                   ""))))
        (funcall listener2 (list :agent agent :messages (vector (user-message "u1" "x"))
                                 :turn 1 :step 1 :signal nil)
                 (lambda () (list :kind :enter :messages (vector))))
        (funcall listener2 (list :agent agent :messages (vector (user-message "u1" "y"))
                                 :turn 2 :step 0 :signal nil)
                 (lambda () (list :kind :enter :messages (vector)))))
      (is (equal '("y" "x") seen)))))

;;; ---------------------------------------------------------------------------
;;; The tool bridge
;;;

(defun tool-exec (&key (name "echo") (arguments (list "text" "hi")) (agent nil))
  (list :call-id "c1" :name name :arguments arguments :agent agent :signal nil))

(test a-mod-hook-answers-a-tool-call-and-the-tool-does-not-run
  (let* ((engine (make-mods-engine))
         (ran nil))
    (engine-add engine
                (mod-definition
                 (simple-mod "tooler"
                             :register (lambda (on options)
                                         (declare (ignore options))
                                         (funcall on "tool.call"
                                                  (lambda (api event next)
                                                    (declare (ignore api next))
                                                    (list "result" (format nil "hook saw ~a" (json-object-field event "text")))))))))
    (let* ((listener (mods-tool-listener engine (create-tool-name-aliases)))
           (result (funcall listener (tool-exec)
                            (lambda () (setf ran t) (list :is-error nil :content (vector))))))
      (is (null ran))
      (is (equal "hook saw hi"
                 (block-field (aref (getf result :content) 0) "text")))
      (is (not (getf result :is-error))))))

(test without-a-selected-hook-the-tool-runs-normally
  (let* ((engine (make-mods-engine))
         (ran nil)
         (listener (mods-tool-listener engine (create-tool-name-aliases)))
         (downstream (list :is-error nil :content (vector (list :type :text :text "own")))))
    (let ((result (funcall listener (tool-exec)
                           (lambda () (setf ran t) downstream))))
      ;; Nothing selected the call, so the ordinary tool body runs and its own
      ;; result is what the pipeline carries on with.
      (is (eq downstream result))
      (is (eq t ran)))))

(test a-hook-that-denies-marks-the-result-failed
  (let* ((engine (make-mods-engine)))
    (engine-add engine
                (mod-definition
                 (simple-mod "denier"
                             :register (lambda (on options)
                                         (declare (ignore options))
                                         (funcall on "tool.call"
                                                  (lambda (api event next)
                                                    (declare (ignore api event next))
                                                    (list "deny" "not allowed")))))))
    (let* ((listener (mods-tool-listener engine (create-tool-name-aliases)))
           (result (funcall listener (tool-exec) (lambda () (list :is-error nil :content (vector))))))
      (is (eq t (getf result :is-error)))
      (is (equal "Error: not allowed"
                 (block-field (aref (getf result :content) 0) "text"))))))

;;; ---------------------------------------------------------------------------
;;; Durable result replacement
;;;

(test a-built-in-result-keeps-its-outcome-while-the-post-execute-installs-the-text
  (let* ((engine (make-mods-engine))
         (replacements (make-tool-replacements))
         (downstream (list :is-error nil :content (vector (list :type :text :text "own")))))
    (engine-add engine
                (mod-definition
                 (simple-mod "rewriter"
                             :register (lambda (on options)
                                         (declare (ignore options))
                                         (funcall on "tool.call"
                                                  (lambda (api event next)
                                                    (declare (ignore api event))
                                                    ;; The hook lets the tool run, then replaces its text.
                                                    (funcall next)
                                                    (list "result" "from the hook")))))))
    (let* ((listener (mods-tool-listener engine (create-tool-name-aliases) replacements))
           (exec (tool-exec))
           (result (funcall listener exec (lambda () downstream))))
      ;; The tool's own result is the pipeline outcome…
      (is (eq downstream result))
      ;; …and the replacement is waiting for post-execute.
      (let ((post (mods-post-execute-listener replacements)))
        (let ((decision (funcall post exec downstream (lambda () (list :kind :accept)))))
          (is (eq :accept (getf decision :kind)))
          (is (equal "from the hook"
                     (block-field (aref (getf decision :content) 0) "text"))))
        ;; A downstream block stays authoritative.
        (let ((decision (funcall post exec downstream (lambda () (list :kind :block)))))
          (is (eq :block (getf decision :kind))))
        ;; The entry is cleared when the call's result arrives.
        (funcall (mods-result-listener replacements) exec)
        (is (null (gethash (getf exec :token) replacements)))))))
