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

(defparameter +bash-dialect+ :bash
  "The one interactive shell dialect this port supports.

Upstream's `ShellDialect' also has `pwsh'; see this file's header for why it is
not ported and why the key remains.")

(defparameter +default-bash-shell+ "/bin/bash"
  "The bash dialect's default executable.")

(defparameter +default-bash-args+ #("--noprofile" "--norc" "-i")
  "The bash dialect's default arguments: interactive and profile-free.

A vector, because the spawn seam's argv is a vector of strings and these splice
straight into it.")

(defparameter +numeric-config-fields+
  '(:rows :cols :scrollback-lines :scrollback-max-bytes :max-read-bytes
    :poll-interval-ms :exact-probe-after-ms :idle-silence-ms :handoff-grace-ms
    :timeout-ms :dispose-grace-ms)
  "Every resolved field the positive-safe-integer rule covers, in schema order.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :backend-type (schemastery:schema-default (schemastery:schema-string)
                                                   "shell")
         :shell-dialect (schemastery:schema-default
                         (schemastery:schema-const +bash-dialect+)
                         +bash-dialect+)
         ;; No default, so an omitted shell specification stays omitted and the
         ;; dialect's own default wins.  A NIL default would instead fail every
         ;; config that omits it, because NIL is not a string.
         :shell-path (schemastery:schema-string)
         :shell-args (schemastery:schema-array (schemastery:schema-string))
         :rows (schemastery:schema-default (schemastery:schema-number) 40)
         :cols (schemastery:schema-default (schemastery:schema-number) 160)
         :scrollback-lines (schemastery:schema-default (schemastery:schema-number) 10000)
         :scrollback-max-bytes (schemastery:schema-default
                                (schemastery:schema-number) 4194304)
         :max-read-bytes (schemastery:schema-default (schemastery:schema-number) 262144)
         :poll-interval-ms (schemastery:schema-default (schemastery:schema-number) 50)
         :exact-probe-after-ms (schemastery:schema-default (schemastery:schema-number) 150)
         :idle-silence-ms (schemastery:schema-default (schemastery:schema-number) 3000)
         :handoff-grace-ms (schemastery:schema-default (schemastery:schema-number) 500)
         :timeout-ms (schemastery:schema-default (schemastery:schema-number) 30000)
         :dispose-grace-ms (schemastery:schema-default (schemastery:schema-number) 3000)))
  "The plugin's configuration shape.

Every numeric default is the original's.  `:SHELL-PATH' and `:SHELL-ARGS' have no
schema default because the dialect decides them, and `:BACKEND-TYPE' is the
registry type a spawn request selects.")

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
`:SHELL-ARGS' is a vector of strings."
  (let* ((path (getf config :shell-path))
         (args (getf config :shell-args))
         (explicit-path (and (stringp path) (plusp (length path))))
         (explicit-args (and (vectorp args) (plusp (length args)))))
    (list :backend-type (getf config :backend-type)
          :shell-dialect (getf config :shell-dialect)
          :shell-path (if explicit-path path +default-bash-shell+)
          :shell-args (if explicit-args args +default-bash-args+)
          :rows (getf config :rows)
          :cols (getf config :cols)
          :scrollback-lines (getf config :scrollback-lines)
          :scrollback-max-bytes (getf config :scrollback-max-bytes)
          :max-read-bytes (getf config :max-read-bytes)
          :poll-interval-ms (getf config :poll-interval-ms)
          :exact-probe-after-ms (getf config :exact-probe-after-ms)
          :idle-silence-ms (getf config :idle-silence-ms)
          :handoff-grace-ms (getf config :handoff-grace-ms)
          :timeout-ms (getf config :timeout-ms)
          :dispose-grace-ms (getf config :dispose-grace-ms))))

(defun validate-config (config)
  "Assert every effective bound of the resolved CONFIG, and answer CONFIG.

The plugin's `apply' runs this over RESOLVE-CONFIG's answer, so the shell
specification is always present and always a string.  Signals
EMPTY-BACKEND-TYPE-ERROR, EMPTY-SHELL-PATH-ERROR, INVALID-CONFIG-NUMBER-ERROR,
READ-CAP-EXCEEDS-RETENTION-ERROR, or HANDOFF-GRACE-BELOW-POLL-ERROR."
  (unless (and (stringp (getf config :backend-type))
               (plusp (length (getf config :backend-type))))
    (error 'empty-backend-type-error))
  (unless (and (stringp (getf config :shell-path))
               (plusp (length (getf config :shell-path))))
    (error 'empty-shell-path-error))
  (dolist (name +numeric-config-fields+)
    (let ((value (getf config name)))
      (unless (and (safe-integer-p value) (plusp value))
        (error 'invalid-config-number-error :name name))))
  (when (> (getf config :max-read-bytes) (getf config :scrollback-max-bytes))
    (error 'read-cap-exceeds-retention-error))
  (when (< (getf config :handoff-grace-ms) (getf config :poll-interval-ms))
    (error 'handoff-grace-below-poll-error))
  config)
