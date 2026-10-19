;;;; matcher.lisp --- event-name patterns and field matchers
;;;;
;;;; Port of `packages/experimental/claude-code-mods/src/matcher.ts'.
;;;;
;;;; Which registered hooks an event selects: the engine's event names, the
;;;; `<namespace>.*' globs a mod may use, and the per-field matchers (`on').
;;;;
;;;; Differences from the original:
;;;;
;;;;   Regexes are tagged plists
;;;;     `RegExp' has no portable counterpart; a matcher value may be
;;;;     `(:REGEXP "pattern")', built with REGEXP-VALUE, and is tested with
;;;;     CL-PPCRE.  A raw string is equality, as the original's is.
;;;;   A matcher is a string-keyed plist
;;;;     `HookMatcher' is a record of event top-level field names; those names are
;;;;     JSON/wire names, so the keys stay strings.
;;;;   Array values are vectors
;;;;     Membership is `VECTOR' (JSON array), and equality applies to every other
;;;;     non-regexp value.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defparameter +engine-events+
  '("tool.call" "tool.check" "tool.describe"
    "prompt.submit" "prompt.fill" "prompt.suggest" "prompt.edit" "prompt.compose"
    "prompt.section" "prompt.context" "prompt.attachment" "skill.prompt"
    "attribution.text"
    "command.run" "command.describe" "config.set" "config.describe"
    "turn.start" "turn.step" "turn.complete"
    "session.start" "session.end" "session.compact" "session.receive"
    "session.send" "session.append" "session.attach" "session.detach"
    "session.measure"
    "agent.offer" "agent.spawn"
    "ui.render" "ui.resolve" "ui.press" "ui.input" "ui.select" "ui.focus"
    "ui.scroll" "ui.close" "ui.message"
    "plugin.register" "engine.create"
    "telemetry.log" "telemetry.mark")
  "The events the engine raises on its own, as opposed to the `<namespace>.<method>'
events a mods API call raises.")

(defparameter +known-events+
  (append +engine-events+
          ;; mods API calls
          '("ui.log" "ui.toast" "ui.status" "ui.notice" "ui.invalidate"
            "ui.open" "ui.panes" "ui.blit" "ui.ask" "ui.copy"
            "command.register" "command.list"
            "tool.register" "tool.list"
            "agent.register" "agent.list"
            "model.complete" "model.fork" "model.classify"
            "prompt.read"
            "turn.abort"
            "session.messages" "session.cwd" "session.root" "session.model"
            "session.turns" "session.id" "session.repo" "session.surface"
            "session.surfaces" "session.usage" "session.version"
            "session.authorize"
            "config.list"
            "settings.read"
            "env.get" "env.set"
            "fs.read" "fs.write" "fs.list" "fs.exists" "fs.stat" "fs.ancestors"
            "store.get" "store.set" "store.delete" "store.keys"
            "state.get" "state.set"
            "clock.now" "clock.sleep" "clock.after" "clock.every"
            "http.fetch"
            "process.run" "process.spawn"
            "mcp.call" "mcp.connect"
            "audio.play" "audio.speak"))
  "Every event name a mod may hook: the engine's events, then every mods API
method as `<namespace>.<method>'.")

(defun %namespace-glob-p (pattern)
  (and (> (length pattern) 2)
       (equal ".*" (subseq pattern (- (length pattern) 2)))))

(defun %namespace-of (pattern)
  (subseq pattern 0 (- (length pattern) 2)))

(defun is-event-pattern (pattern)
  "Whether PATTERN is an exact event name, `*', or a `<namespace>.*' glob."
  (cond
    ((equal pattern "*") t)
    ((%namespace-glob-p pattern)
     (let ((prefix (format nil "~a." (%namespace-of pattern))))
       (and (plusp (length (%namespace-of pattern)))
            (some (lambda (event) (eql 0 (search prefix event))) +known-events+))))
    (t (not (null (member pattern +known-events+ :test #'equal))))))

(defun event-matches (pattern event)
  "Whether the registered PATTERN selects EVENT.

`*' selects every event except the telemetry ones, which a mod hooks by name or
as `telemetry.*'."
  (cond
    ((equal pattern event) t)
    ((equal pattern "*") (not (eql 0 (search "telemetry." event))))
    ((%namespace-glob-p pattern)
     (eql 0 (search (format nil "~a." (%namespace-of pattern)) event)))
    (t nil)))

;;; ---------------------------------------------------------------------------
;;; Field matchers
;;; ---------------------------------------------------------------------------

(defstruct (regexp-value (:constructor make-regexp-value (pattern source)))
  "A matcher value tested as a regular expression."
  (pattern nil :read-only t)
  (source "" :read-only t))

(defun regexp-value (source)
  "A matcher value that tests strings with the regular expression SOURCE."
  (make-regexp-value (ppcre:create-scanner source) source))

(defun value-matches (expected actual)
  "Whether the matcher EXPECTED accepts ACTUAL.

A regexp value tests the string form of a string or number; a vector is
membership; anything else is equality."
  (cond
    ((regexp-value-p expected)
     (and (typep actual '(or string number))
          (ppcre:scan (regexp-value-pattern expected) (princ-to-string actual))
          t))
    ((and (vectorp expected) (not (stringp expected)))
     (not (null (member actual (coerce expected 'list) :test #'equal))))
    (t (equal expected actual))))

(defun %object (value)
  (if (json-object-p value) value +empty-object+))

(defun matcher-matches (matcher input)
  "Whether every matcher field accepts INPUT's top-level field of the same name."
  (let ((object (%object input)))
    (loop for (field expected) on matcher by #'cddr
          always (multiple-value-bind (actual present)
                     (json-object-field object field)
                   (and present (value-matches expected actual))))))

(defun describe-matcher (matcher)
  "MATCHER rendered the way `claude plugin validate' prints it: `{field=value,...}'."
  (if (null matcher)
      ""
      (format nil "{~{~a~^,~}}"
              (loop for (field expected) on matcher by #'cddr
                    collect (format nil "~a=~a" field
                                    (cond
                                      ((regexp-value-p expected)
                                       (regexp-value-source expected))
                                      ((and (vectorp expected) (not (stringp expected)))
                                       (format nil "~{~a~^|~}" (coerce expected 'list)))
                                      (t (princ-to-string expected))))))))
