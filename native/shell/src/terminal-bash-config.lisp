;;;; config.lisp --- validated configuration for the local PTY backend
;;;;
;;;; Port of `terminal/terminal-bash/src/config.ts'.
;;;;
;;;; Five differences from the original:
;;;;
;;;;   The pwsh dialect is not ported
;;;;     `ShellDialect' is `'bash' | 'pwsh'' upstream and the dialect selects the
;;;;     default executable, the default arguments, and — in INDEX.LISP — a whole
;;;;     bootstrap path built around a PowerShell prompt function.  The goal
;;;;     records `terminal-pwsh' as out of scope, so the dialect is a one-member
;;;;     vocabulary here: a configuration that states `:PWSH' is refused by the
;;;;     schema rather than silently downgraded to bash, and the dialect key
;;;;     survives so a deployment's config file still reads the same.
;;;;   Configuration keys are hyphenated
;;;;     `backendType' is `:BACKEND-TYPE' here, which is how this port spells
;;;;     every multi-word key.
;;;;   The resolved configuration is a plist
;;;;     `ResolvedConfig' upstream is the same object with three members
;;;;     overwritten.  A plist has no place to overwrite in, so RESOLVE-CONFIG
;;;;     answers a fresh one spelled in schema order, which is also what makes the
;;;;     dialect defaults visible to a caller holding the raw config.
;;;;   Schema validation and bound validation are two calls
;;;;     Upstream has one `validateConfig' function and a separate `Config' schema
;;;;     object; `apply' runs the resolver and then the function, and the loader
;;;;     runs the object.  The object's job is here CHECK-CONFIG and the function's
;;;;     is VALIDATE-CONFIG, because the two see different shapes: the schema sees
;;;;     a raw config that may omit the shell specification, the bounds see the
;;;;     resolved one that always has it.
;;;;   The numeric check names the field from a table
;;;;     `Object.entries' enumerates the resolved object's own keys, so the
;;;;     original can build the sentence from whatever it found.  The fields are
;;;;     enumerated here instead, which is the same set and a spelling a reader can
;;;;     check against the schema.

(in-package #:eikonal.harness.native.terminal-bash)

(alexandria:define-constant +bash-dialect+ :bash
  :test #'equalp
  :documentation "The one interactive shell dialect this port supports.

Upstream's `ShellDialect' also has `pwsh'; see this file's header for why it is
not ported and why the key remains.")

(alexandria:define-constant +default-bash-shell+ "/bin/bash"
  :test #'equalp
  :documentation "The bash dialect's default executable.")

(defparameter +default-bash-args+ #("--noprofile" "--norc" "-i")
  "The bash dialect's default arguments: interactive and profile-free.

A vector, because the spawn seam's argv is a vector of strings and these splice
straight into it.")

(alexandria:define-constant +numeric-config-fields+ '(:rows :cols :scrollback-lines :scrollback-max-bytes :max-read-bytes
    :poll-interval-ms :exact-probe-after-ms :idle-silence-ms :handoff-grace-ms
    :timeout-ms :dispose-grace-ms)
  :test #'equalp
  :documentation "Every resolved field the positive-safe-integer rule covers, in schema order.")

(defconfig terminal-bash-config
  ((backend-type
    :type :string
    :default "shell"
    :documentation "The registry type a spawn request selects.")
   (shell-dialect
    :type (:member :bash)
    :default :bash
    :schema (schema-default
             (schema-const +bash-dialect+)
             +bash-dialect+)
    :documentation "The one interactive shell dialect this port supports.")
   (shell-path
    :type :string
    :documentation "The shell executable, or NIL for the dialect default.")
   (shell-args
    :type t
    :default #()
    :schema (schema-array (schema-string))
    :documentation "The shell arguments, or NIL for the dialect default.")
   (rows :type :number :default 40
         :documentation "The PTY row count.")
   (cols :type :number :default 160
         :documentation "The PTY column count.")
   (scrollback-lines :type :number :default 10000
                     :documentation "The bounded scrollback line count.")
   (scrollback-max-bytes :type :number :default 4194304
                         :documentation "The bounded scrollback byte cap.")
   (max-read-bytes :type :number :default 262144
                   :documentation "The per-read byte cap.")
   (poll-interval-ms :type :number :default 50
                     :documentation "The readiness polling interval.")
   (exact-probe-after-ms :type :number :default 150
                         :documentation "When the exact readiness probe begins.")
   (idle-silence-ms :type :number :default 3000
                    :documentation "The idle-silence settle threshold.")
   (handoff-grace-ms :type :number :default 500
                     :documentation "The handoff grace period.")
   (timeout-ms :type :number :default 30000
               :documentation "The session timeout in milliseconds.")
   (dispose-grace-ms :type :number :default 3000
                     :documentation "The SIGTERM-to-SIGKILL grace period.")))

(defun %config-plist (configuration)
  "Answer CONFIGURATION's fields as the plist the schema and resolver read.

CONFIGURATION is a TERMINAL-BASH-CONFIG built by the composition entry; a raw
plist passes through.  A NIL-valued optional shell specification is omitted, so
an absent shell path stays absent rather than becoming a stated null."
  (if (not (typep configuration 'terminal-bash-config))
      configuration
      (let ((view configuration)
            (path (terminal-bash-config-shell-path configuration))
            (args (terminal-bash-config-shell-args configuration)))
        (append
         (list :backend-type (terminal-bash-config-backend-type view)
               :shell-dialect (terminal-bash-config-shell-dialect view))
         (when path (list :shell-path path))
         (when args (list :shell-args args))
         (list :rows (terminal-bash-config-rows view)
               :cols (terminal-bash-config-cols view)
               :scrollback-lines (terminal-bash-config-scrollback-lines view)
               :scrollback-max-bytes (terminal-bash-config-scrollback-max-bytes view)
               :max-read-bytes (terminal-bash-config-max-read-bytes view)
               :poll-interval-ms (terminal-bash-config-poll-interval-ms view)
               :exact-probe-after-ms (terminal-bash-config-exact-probe-after-ms view)
               :idle-silence-ms (terminal-bash-config-idle-silence-ms view)
               :handoff-grace-ms (terminal-bash-config-handoff-grace-ms view)
               :timeout-ms (terminal-bash-config-timeout-ms view)
               :dispose-grace-ms (terminal-bash-config-dispose-grace-ms view))))))

(defun %as-config (configuration)
  "Answer CONFIGURATION as a TERMINAL-BASH-CONFIG instance.

A raw plist may carry fields this backend does not own (a merged row); only the
fields TERMINAL-BASH-CONFIG declares are kept, which is the tolerance the former
view's JSON-OBJECT-FIELD reads had."
  (if (typep configuration 'terminal-bash-config)
      configuration
      (let ((known (mapcar
                    (lambda (field)
                      (intern (symbol-name (config-field-name field)) :keyword))
                    (config-schema-fields terminal-bash-config-schema))))
        (make-terminal-bash-config
         (loop for (key value) on (or configuration '()) by #'cddr
               when (member key known :test #'eq)
                 append (list key value))))))

(defun safe-integer-p (value)
  "Whether VALUE is an integer a double-float could carry without loss.

`Number.isSafeInteger' over a value already known to be an integer.  A Common Lisp
integer is arbitrary precision, so the bound is what the original's check is
actually about: a count some later float arithmetic can still hold exactly."
  (and (integerp value)
       (<= (abs value) (1- (ash 1 53)))))

(defun check-config (config)
  "Validate CONFIG against the row's schema before it is resolved.

Answers the schema-resolved configuration, so a deployment that states nothing
still gets every numeric default."
  (schema-validate terminal-bash-config-native-schema (%config-plist config)))

(defun resolve-config (config)
  "Resolve CONFIG's per-dialect shell specification.

An unset or empty `:SHELL-PATH'/`:SHELL-ARGS' selects the bash dialect's defaults,
while a non-empty explicit value always wins.  The schema library drops a member with no
default when its key is absent, so emptiness — not just absence — means `dialect
default', exactly as the original's comment says of the materialized `[]'.

Answers a fresh plist in schema order, whose `:SHELL-PATH' is a string and whose
`:SHELL-ARGS' is a vector of strings.  Consumers that read fields repeatedly wrap
it with MAKE-TERMINAL-BASH-CONFIG."
  (let* ((view (%as-config config))
         (path (terminal-bash-config-shell-path view))
         (args (terminal-bash-config-shell-args view))
         (explicit-path (and (stringp path) (plusp (length path))))
         (explicit-args (and (vectorp args) (plusp (length args)))))
    (list :backend-type (terminal-bash-config-backend-type view)
          :shell-dialect (terminal-bash-config-shell-dialect view)
          :shell-path (if explicit-path path +default-bash-shell+)
          :shell-args (if explicit-args args +default-bash-args+)
          :rows (terminal-bash-config-rows view)
          :cols (terminal-bash-config-cols view)
          :scrollback-lines (terminal-bash-config-scrollback-lines view)
          :scrollback-max-bytes (terminal-bash-config-scrollback-max-bytes view)
          :max-read-bytes (terminal-bash-config-max-read-bytes view)
          :poll-interval-ms (terminal-bash-config-poll-interval-ms view)
          :exact-probe-after-ms (terminal-bash-config-exact-probe-after-ms view)
          :idle-silence-ms (terminal-bash-config-idle-silence-ms view)
          :handoff-grace-ms (terminal-bash-config-handoff-grace-ms view)
          :timeout-ms (terminal-bash-config-timeout-ms view)
          :dispose-grace-ms (terminal-bash-config-dispose-grace-ms view))))

(defun validate-config (config)
  "Assert every effective bound of the resolved CONFIG, and answer the view.

ACTIVATE runs this over RESOLVE-CONFIG's answer, so the shell
specification is always present and always a string.  Signals
EMPTY-BACKEND-TYPE-ERROR, EMPTY-SHELL-PATH-ERROR, INVALID-CONFIG-NUMBER-ERROR,
READ-CAP-EXCEEDS-RETENTION-ERROR, or HANDOFF-GRACE-BELOW-POLL-ERROR."
  (let ((config (%as-config config)))
    (unless (and (stringp (terminal-bash-config-backend-type config))
                 (plusp (length (terminal-bash-config-backend-type config))))
      (error 'empty-backend-type-error))
    (unless (and (stringp (terminal-bash-config-shell-path config))
                 (plusp (length (terminal-bash-config-shell-path config))))
      (error 'empty-shell-path-error))
    (dolist (name +numeric-config-fields+)
      (let ((value (slot-value
                    config
                    (intern (symbol-name name)
                            (symbol-package 'terminal-bash-config)))))
        (unless (and (safe-integer-p value) (plusp value))
          (error 'invalid-config-number-error :name name))))
    (when (> (terminal-bash-config-max-read-bytes config)
             (terminal-bash-config-scrollback-max-bytes config))
      (error 'read-cap-exceeds-retention-error))
    (when (< (terminal-bash-config-handoff-grace-ms config)
             (terminal-bash-config-poll-interval-ms config))
      (error 'handoff-grace-below-poll-error))
    config))
