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

(in-package #:eikonal.harness.terminal.terminal-bash)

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
    (:documentation
     "The local PTY backend's resolved configuration, as an object.

The plugin's CONFIG slot and RESOLVE-CONFIG both speak the wire plist; this view
is what the backend, its sessions, and the bounds check read, so a field is named
rather than looked up by keyword."
     :schema +config-schema+
     :schema-documentation
     "The plugin's configuration shape.

Every numeric default is the original's.  `:SHELL-PATH' and `:SHELL-ARGS' have no
schema default because the dialect decides them, and `:BACKEND-TYPE' is the
registry type a spawn request selects.")
  (backend-type :type :string :schema-default "shell")
  (shell-dialect
   :schema (schemastery:schema-default
            (schemastery:schema-const +bash-dialect+)
            +bash-dialect+))
  (shell-path :type :string)
  (shell-args :schema (schemastery:schema-array (schemastery:schema-string)))
  (rows :type :number :schema-default 40)
  (cols :type :number :schema-default 160)
  (scrollback-lines :type :number :schema-default 10000)
  (scrollback-max-bytes :type :number :schema-default 4194304)
  (max-read-bytes :type :number :schema-default 262144)
  (poll-interval-ms :type :number :schema-default 50)
  (exact-probe-after-ms :type :number :schema-default 150)
  (idle-silence-ms :type :number :schema-default 3000)
  (handoff-grace-ms :type :number :schema-default 500)
  (timeout-ms :type :number :schema-default 30000)
  (dispose-grace-ms :type :number :schema-default 3000))

(defun safe-integer-p (value)
  "Whether VALUE is an integer a double-float could carry without loss.

`Number.isSafeInteger' over a value already known to be an integer.  A Common Lisp
integer is arbitrary precision, so the bound is what the original's check is
actually about: a count some later float arithmetic can still hold exactly."
  (and (integerp value)
       (<= (abs value) (1- (ash 1 53)))))

(defun check-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot.

Answers the schema-resolved configuration, so a deployment that states nothing
still gets every numeric default."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-config (config)
  "Resolve CONFIG's per-dialect shell specification.

An unset or empty `:SHELL-PATH'/`:SHELL-ARGS' selects the bash dialect's defaults,
while a non-empty explicit value always wins.  Schemastery drops a member with no
default when its key is absent, so emptiness — not just absence — means `dialect
default', exactly as the original's comment says of the materialized `[]'.

Answers a fresh plist in schema order, whose `:SHELL-PATH' is a string and whose
`:SHELL-ARGS' is a vector of strings.  Consumers that read fields repeatedly wrap
it with MAKE-TERMINAL-BASH-CONFIG."
  (let* ((view (make-terminal-bash-config config))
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

The plugin's `apply' runs this over RESOLVE-CONFIG's answer, so the shell
specification is always present and always a string.  Signals
EMPTY-BACKEND-TYPE-ERROR, EMPTY-SHELL-PATH-ERROR, INVALID-CONFIG-NUMBER-ERROR,
READ-CAP-EXCEEDS-RETENTION-ERROR, or HANDOFF-GRACE-BELOW-POLL-ERROR."
  (let ((config (make-terminal-bash-config config)))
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
