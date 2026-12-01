;;;; index.lisp --- the shell environment registry plugin
;;;;
;;;; Port of `packages/shell/shell-env/src/index.ts'.
;;;;
;;;; The `ctx.shellEnv` registry of trusted, per-execution `DSH_*` variables
;;;; consumed by the model-facing shell tools.  Built-in shell facts are owned by
;;;; the registry itself while plugins can register additional, enumerable facts
;;;; with effect-scoped disposal.
;;;;
;;;; Eight differences from the original:
;;;;
;;;;   Configuration keys are hyphenated, and the schema is this port's
;;;;     `dshHome' is `:DSH-HOME' here, which is how this port spells every
;;;;     multi-word key, and the schema is SCHEMA-OBJECT over SCHEMA-STRING — the
;;;;     port's `schemastery' rather than zod.  `static Config' on a service
;;;;     subclass becomes the service's CONFIG, as it does for every other ported
;;;;     service.
;;;;   The service name is the symbol SHELL-ENV, not the string "shellEnv"
;;;;     `super(ctx, 'shellEnv')' names the service and a consumer reads it as the
;;;;     property `ctx.shellEnv'; this port resolves a service by a kebab-case
;;;;     symbol, so the name is +SHELL-ENV-SERVICE-NAME+.
;;;;   A contributor is a plist and its resolver is a function
;;;;     `BashEnvContributor' is an interface of `name', `variables', and a
;;;;     `resolve' method; a plist carries the shape, so the three readers below
;;;;     name the members and the resolver is called with one argument.
;;;;   A variable is a plist and a `DSH_*' environment is an alist
;;;;     `DshEnvironment' is `Record<DshEnvironmentKey, string>' and the
;;;;     subprocess seam spells it an alist of (NAME . VALUE); a variable is
;;;;     `{description}', which a plist carries.
;;;;   `Object.hasOwn' is an ASSOC presence test
;;;;     A contributor's returned key must be one it declared, and "the property is
;;;;     absent" is "the key is absent from the alist" — which is what an ASSOC with
;;;;     STRING= asks.  A NIL value under a present key is a present declaration
;;;;     holding NIL, exactly as upstream.
;;;;   An execution is a plist and its agent is read by presence
;;;;     `execution.agent !== undefined' is `(member :agent execution)': NIL is both
;;;;     false and the empty list here, so the built-in `DSH_SESSION_ID' fact turns
;;;;     on whether the key was STATED, not on its value.
;;;;   Ordering is by code point
;;;;     `localeCompare' is STRING<, which LOG.MD's §4.5 records as this port's
;;;;     standing difference: directory listings and every other sort use code-point
;;;;     order.
;;;;   `register' answers the effect's disposer directly
;;;;     The original wraps the effect disposer in `() => void dispose()'; the
;;;;     effect's own disposer is that thunk here, so it is returned as it is.

(in-package #:eikonal.harness.shell.shell-env)

;;; ---------------------------------------------------------------------------
;;; Names this module owns, and the reserved keys
;;; ---------------------------------------------------------------------------

(defconstant +shell-env-service-name+ 'shell-env
  "The name the registry registers under, as a context key.

The original names it with the string \"shellEnv\", which is the property a
consumer reaches.  See EIKONAL.HARNESS.SHELL.SHELL's +SHELL-SERVICE-NAME+ for why this port's
service names are symbols a consumer imports rather than strings it spells.")

(defparameter +dsh-shell-key+ (concatenate 'string +dsh-env-prefix+ "SHELL")
  "The managed key naming the harness shell itself.")

(defparameter +dsh-session-id-key+ (concatenate 'string +dsh-env-prefix+ "SESSION_ID")
  "The managed key naming the calling session's id.")

(defparameter +reserved-bash-env-keys+
  (list +eikonal.harness.home-env+ +dsh-shell-key+ +dsh-session-id-key+)
  "The keys the registry itself owns, which no contributor may claim.

A parameter rather than a constant: its value is built from two strings this file
computes at load time, so it is not a compile-time constant.  The two keys are
still named +...+ because they are fixed once the prefix is known.")

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :dsh-home (schemastery:schema-string)))
  "The plugin's configuration shape; every member is optional.

`:DSH-HOME' has no schema default on purpose: the built-in facts resolve from the
ambient `$DSH_HOME' or `~/.dsh' when it is absent, which is the home-paths
precedence.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the service's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; The contributor vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +whitespace-characters+ '(#\Space #\Tab #\Newline #\Return #\Page #\Linefeed)
  :test #'equalp
  :documentation "The characters a blank name or description is trimmed of.

The original asks `value.trim().length === 0' in JavaScript, whose `trim' strips
the Unicode space separators plus the line terminators.  These six are the ones a
Common Lisp string from a config file or from a model can carry.")

(defun %blank-p (value)
  "Whether VALUE is a string holding nothing but whitespace, or not a string."
  (or (not (stringp value))
      (zerop (length (string-trim +whitespace-characters+ value)))))

(defun %upper-case-letter-p (character)
  "Whether CHARACTER is one of A through Z."
  (and (char>= character #\A) (char<= character #\Z)))

(defun valid-bash-env-key-p (key)
  "Whether KEY is a managed `DSH_*' name a contributor may declare.

The original's `key.startsWith(DSH_ENV_PREFIX) && /^[A-Z][A-Z0-9_]*$/.test(suffix)':
the suffix after the prefix must begin with an upper-case letter and hold only
upper-case letters, digits, and underscores."
  (and (stringp key)
       (>= (length key) (length +dsh-env-prefix+))
       (string= +dsh-env-prefix+ key
                :end1 (length +dsh-env-prefix+)
                :end2 (length +dsh-env-prefix+))
       (let ((suffix (subseq key (length +dsh-env-prefix+))))
         (and (plusp (length suffix))
              (%upper-case-letter-p (char suffix 0))
              (every (lambda (character)
                       (or (%upper-case-letter-p character)
                           (digit-char-p character 10)
                           (char= character #\_)))
                     suffix)))))

(defun bash-env-contributor-name (contributor)
  "CONTRIBUTOR's stable name, used in diagnostics and duplicate detection."
  (getf contributor :name))

(defun bash-env-contributor-variables (contributor)
  "CONTRIBUTOR's declared keys, an alist of (KEY . VARIABLE).

KEY is a `DSH_*' environment variable name and VARIABLE is a plist recording its
model-visible description."
  (getf contributor :variables))

(defun bash-env-contributor-resolve (contributor)
  "CONTRIBUTOR's resolver: a function of one execution answering its current values.

The answer is a partial alist of (KEY . VALUE) pairs, each key declared in
+BASH-ENV-CONTRIBUTOR-VARIABLES+."
  (getf contributor :resolve))

(defun bash-env-variable-description (variable)
  "VARIABLE's concise description of the environment fact it represents."
  (getf variable :description))

(defun make-bash-env-variable-info (key description contributor)
  "Build one enumerable declaration, as SHELL-ENV-REGISTRY-LIST answers it."
  (list :contributor contributor :description description :key key))

(defun bash-env-variable-info-contributor (info)
  "The contributor that owns INFO's variable."
  (getf info :contributor))

(defun bash-env-variable-info-description (info)
  "INFO's variable description."
  (getf info :description))

(defun bash-env-variable-info-key (info)
  "INFO's declared `DSH_*' environment variable name."
  (getf info :key))

(defun bash-env-value (environment key)
  "KEY's value in an environment alist, or NIL when the key is absent."
  (cdr (assoc key environment :test #'string=)))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(cordis:defservice shell-env-registry (cordis:service)
    ((contributors :initform (make-hash-table :test #'equal)
                   :accessor %contributors)
     (key-owners :initform (make-hash-table :test #'equal)
                 :accessor %key-owners)
     (dsh-home :initform nil :accessor shell-env-registry-dsh-home))
  :provide +shell-env-service-name+
  :config #'validate-config
  :documentation
  "Registry (`ctx.shellEnv') for trusted, per-execution `DSH_*' variables.

The namespace is rebuilt for every model shell call: ambient `DSH_*' values are
discarded by the executor, then this registry's current snapshot is injected.
Built-in shell facts remain owned here while plugins can register additional,
enumerable facts with effect-scoped disposal.

CONTRIBUTORS is the registered contributions by name and KEY-OWNERS the current
owner of each declared key, so a conflict is detectable before the first command.")

(defmethod initialize-instance :after ((registry shell-env-registry)
                                       &key &allow-other-keys)
  "Resolve the harness home once, before any contributor can be registered."
  (setf (shell-env-registry-dsh-home registry)
        (resolve-dsh-home (getf (cordis:service-config registry) :dsh-home)))
  nil)

(defun shell-env-registry-register (registry contributor)
  "Register CONTRIBUTOR, and answer the disposer that unregisters it.

CONTRIBUTOR is `(:NAME … :VARIABLES ALIST :RESOLVE FN)'.  Names and keys are
unique and built-in keys are reserved; registration is an effect on the calling
fiber, so a plugin's unload removes its contribution.  The returned disposer
removes exactly this contribution.

Signals EMPTY-CONTRIBUTOR-NAME-ERROR, DUPLICATE-CONTRIBUTOR-ERROR,
INVALID-BASH-ENV-KEY-ERROR, RESERVED-BASH-ENV-KEY-ERROR,
BLANK-VARIABLE-DESCRIPTION-ERROR, or BASH-ENV-KEY-CONFLICT-ERROR."
  (cordis:context-effect
   (cordis:service-ctx registry)
   (lambda ()
     (%validate-contributor registry contributor)
     (let ((name (bash-env-contributor-name contributor)))
       (setf (gethash name (%contributors registry)) contributor)
       (dolist (pair (bash-env-contributor-variables contributor))
         (setf (gethash (car pair) (%key-owners registry)) name))
       (lambda ()
         (remhash name (%contributors registry))
         (dolist (pair (bash-env-contributor-variables contributor))
           (remhash (car pair) (%key-owners registry)))
         nil)))
   "bashEnv.register()"))

(defun shell-env-registry-collect (registry execution)
  "Build the trusted `DSH_*' snapshot for EXECUTION, as an alist.

The registry's built-in facts come first — `DSH_HOME' and `DSH_SHELL' — and
`DSH_SESSION_ID' joins them when EXECUTION states a calling agent.  Every
contributor's current values are then merged in contributor-name order, and the
answer is sorted by variable name.  An entry here can never displace a built-in,
because a contributor cannot own a reserved key.

Signals UNDECLARED-BASH-ENV-KEY-ERROR when a contributor returns a key it never
declared and NON-STRING-BASH-ENV-VALUE-ERROR when a value is not a string."
  (let ((values (list (cons +eikonal.harness.home-env+ (shell-env-registry-dsh-home registry))
                      (cons +dsh-shell-key+ "1"))))
    (when (member :agent execution)
      (let ((agent (getf execution :agent)))
        (setf values (append values
                             (list (cons +dsh-session-id-key+
                                         (session-header-id
                                          (session-header (agent-session agent)))))))))
    (dolist (name (sort (loop for name being the hash-keys of (%contributors registry)
                              collect name)
                        #'string<))
      (let* ((contributor (gethash name (%contributors registry)))
             (declared (bash-env-contributor-variables contributor))
             (resolved (funcall (bash-env-contributor-resolve contributor) execution)))
        (dolist (pair resolved)
          (let ((key (car pair))
                (value (cdr pair)))
            (unless (assoc key declared :test #'string=)
              (error 'undeclared-bash-env-key-error :contributor name :key key))
            (unless (stringp value)
              (error 'non-string-bash-env-value-error :contributor name :key key))
            (setf values (append values (list (cons key value))))))))
    (sort values (lambda (left right) (string< (car left) (car right))))))

(defun shell-env-registry-list (registry)
  "Enumerate plugin-contributed variables, in variable-name order.

Answers each declaration as a plist `(:CONTRIBUTOR … :DESCRIPTION … :KEY …)',
without executing any resolver.  The registry-owned built-ins are not included."
  (let ((rows '()))
    (maphash (lambda (name contributor)
               (dolist (pair (bash-env-contributor-variables contributor))
                 (push (make-bash-env-variable-info
                        (car pair)
                        (bash-env-variable-description (cdr pair))
                        name)
                       rows)))
             (%contributors registry))
    (sort rows (lambda (left right)
                 (string< (bash-env-variable-info-key left)
                          (bash-env-variable-info-key right))))))

;;; ---------------------------------------------------------------------------
;;; Registration validation
;;; ---------------------------------------------------------------------------

(defun %validate-contributor (registry contributor)
  "Refuse CONTRIBUTOR's declaration before any of it is installed.

Signals as SHELL-ENV-REGISTRY-REGISTER documents."
  (let ((name (bash-env-contributor-name contributor)))
    (when (%blank-p name)
      (error 'empty-contributor-name-error))
    (when (gethash name (%contributors registry))
      (error 'duplicate-contributor-error :name name))
    (dolist (pair (bash-env-contributor-variables contributor))
      (let ((key (car pair))
            (variable (cdr pair)))
        (unless (valid-bash-env-key-p key)
          (error 'invalid-bash-env-key-error :contributor name :key key))
        (when (member key +reserved-bash-env-keys+ :test #'string=)
          (error 'reserved-bash-env-key-error :contributor name :key key))
        (when (%blank-p (bash-env-variable-description variable))
          (error 'blank-variable-description-error :contributor name :key key))
        (let ((owner (gethash key (%key-owners registry))))
          (when owner
            (error 'bash-env-key-conflict-error
                   :key key :owner owner :contributor name)))))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(cordis:defplugin-class shell-env () ()
  :config #'validate-config)

(defmethod cordis:activate ((plugin shell-env) scope)
  "Load the shell-env plugin: register the `ctx.shellEnv' registry service.

CONFIG is the home-directory configuration for the built-in variables, already
validated and defaulted by the schema."
  (declare (ignore scope))
  (make-instance 'shell-env-registry
                 :ctx (cordis:lifecycle-plugin-ctx plugin)
                 :config (cordis:lifecycle-plugin-config plugin)))
