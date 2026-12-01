;;;; config.lisp --- validated configuration for the persistent-bash tool
;;;;
;;;; Port of `Config', `ResolvedConfig', and the four assertions in `apply' of
;;;; `shell/tool-bash-persistent/src/index.ts'.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   Configuration keys are hyphenated
;;;;     `backendType' is `:BACKEND-TYPE' here, `timeoutMs' is `:TIMEOUT-MS', and
;;;;     `maxOutputChars' is `:MAX-OUTPUT-CHARS', which is how this port spells
;;;;     every multi-word key.
;;;;   The schema and the bounds are two calls
;;;;     Upstream has one `Config' schema object and four inline assertions.
;;;;     The object's job is CHECK-CONFIG here and the assertions' is
;;;;     VALIDATE-CONFIG, because the two see different shapes: the schema sees
;;;;     whatever the loader was handed, the assertions see the resolved config
;;;;     with every member present.
;;;;   The resolved configuration is a plist
;;;;     `ResolvedConfig' upstream is a fresh object built with `??' defaults.  A
;;;;     plist has no place to fill in, so RESOLVE-CONFIG builds one — which also
;;;;     means the four `??' fallbacks stay visible even though the schema already
;;;;     defaulted every member, exactly as upstream's do.
;;;;   The numeric check names the field from a table
;;;;     `resolved.timeoutMs' and `resolved.maxOutputChars' are checked by name
;;;;     here, so the sentence is built from one table rather than spelled twice.

(in-package #:eikonal.harness.native.tool-bash-persistent)

(defparameter +default-description+
  (concatenate 'string
               "Run commands in a persistent bash shell. State, including the "
               "current directory and exported environment variables, persists "
               "across calls for this agent.")
  "What the model is told the tool does, verbatim.")

(alexandria:define-constant +numeric-config-fields+ '(:timeout-ms :max-output-chars)
  :test #'equalp
  :documentation "Every resolved field the positive-safe-integer rule covers, in schema order.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :backend-type (schemastery:schema-default (schemastery:schema-string)
                                                   "shell")
         :timeout-ms (schemastery:schema-default (schemastery:schema-number) 300000)
         :max-output-chars (schemastery:schema-default (schemastery:schema-number) 16000)
         :description (schemastery:schema-default (schemastery:schema-string)
                                                  +default-description+)))
  "The service's configuration shape.

Every default is the original's.  `:DESCRIPTION' is what a deployment overrides to
describe its own environment to the model.")

(alexandria:define-constant +whitespace-characters+ '(#\Space #\Tab #\Newline #\Return #\Page #\Linefeed)
  :test #'equalp
  :documentation "The characters TRIMMED-vs-blank reads as whitespace.

The original asks `value.trim().length === 0' in JavaScript, whose `trim' strips
the Unicode space separators plus the line terminators.  These six are the ones a
Common Lisp string from a config file or from a model can carry.")

(defun blank-p (value)
  "Whether VALUE is a string holding nothing but whitespace, or not a string.

The counterpart of `value.trim().length === 0', which is also true of an absent
member.  A non-string is blank for the same reason: it cannot state a command."
  (or (not (stringp value))
      (zerop (length (string-trim +whitespace-characters+ value)))))

(defun safe-integer-p (value)
  "Whether VALUE is an integer a double-float could carry without loss.

`Number.isSafeInteger' over a value already known to be an integer.  A Common Lisp
integer is arbitrary precision, so the bound is what the original's check is
actually about."
  (and (integerp value)
       (<= (abs value) (1- (ash 1 53)))))

(defun check-config (config)
  "Validate CONFIG against the service's schema, for the service's configuration slot.

Answers the schema-resolved configuration, so a deployment that states nothing
gets every default."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-config (config)
  "Build the resolved configuration from CONFIG, filling in every default.

Upstream spells each member as `config.x ?? default' over an already-defaulted
object; a plist has to be rebuilt, so each fallback is stated here once."
  (list :backend-type (or (getf config :backend-type) "shell")
        :timeout-ms (or (getf config :timeout-ms) 300000)
        :max-output-chars (or (getf config :max-output-chars) 16000)
        :description (or (getf config :description) +default-description+)))

(defun validate-config (config)
  "Assert every effective bound of the resolved CONFIG, and answer CONFIG.

Signals EMPTY-BACKEND-TYPE-ERROR, INVALID-CONFIG-NUMBER-ERROR, or
EMPTY-DESCRIPTION-ERROR."
  (when (blank-p (getf config :backend-type))
    (error 'empty-backend-type-error))
  (dolist (name +numeric-config-fields+)
    (let ((value (getf config name)))
      (unless (and (safe-integer-p value) (plusp value))
        (error 'invalid-config-number-error :name name))))
  (when (blank-p (getf config :description))
    (error 'empty-description-error))
  config)
