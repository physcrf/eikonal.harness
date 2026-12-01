;;;; index.lisp --- the shell environment registry as a native service
;;;;
;;;; Port of `packages/shell/shell-env/src/index.ts', and of the Cordis service
;;;; shape into a native one.
;;;;
;;;; The `ctx.shellEnv` registry of trusted, per-execution `DSH_*` variables
;;;; consumed by the model-facing shell tools.  Built-in shell facts are owned by
;;;; the registry itself while plugins can register additional, enumerable facts
;;;; with effect-scoped disposal.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Configuration keys are hyphenated, and the schema is this port's
;;;;     `dshHome' is `:DSH-HOME' here, which is how this port spells every
;;;;     multi-word key, and the schema is SCHEMA-OBJECT over SCHEMA-STRING — the
;;;;     port's `schemastery' rather than zod.  `static Config' on a service
;;;;     subclass becomes the service's CONFIGURATION, as it does for every other
;;;;     ported service.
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
;;;;   `register' is owned by the native service rather than the caller's fiber
;;;;     The original installs the contribution as an effect on the calling
;;;;     context and answers the effect's disposer.  A native service is the
;;;;     owner here: REGISTER appends the same disposer to the service's stack and
;;;;     answers it, so calling it early withdraws exactly this contribution and
;;;;     DEACTIVATE withdraws every contribution still registered.  The legacy
;;;;     package keeps its effect-scoped behaviour for its own class; the bridge
;;;;     at the end of this file lets that legacy function operate on this class
;;;;     while its context is still the owner.
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' becomes SHELL-ENV-SERVICE.  The registration context
;;;;     is a constructor argument because the legacy bridge still asks for it;
;;;;     no body resolves a service through `cordis:context-get'.  ACTIVATE keeps
;;;;     the disposer stack and DEACTIVATE runs it in reverse.  The plugin's
;;;;     service registration is the adapter's job (`:provide' in the tree row).

(in-package #:eikonal.harness.native.shell-env)

;;; ---------------------------------------------------------------------------
;;; Names this module owns, and the reserved keys
;;; ---------------------------------------------------------------------------

;; +SHELL-ENV-SERVICE-NAME+ is imported from the legacy package: the row's
;; `:provide' alist maps this service onto that exact symbol, so both sides must
;; name one symbol.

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
  "Validate CONFIG against the plugin's schema, for the service's CONFIGURATION slot."
  (schemastery:schema-validate +config-schema+ config))

(defun %resolve-config (config)
  "Validate CONFIG, re-signalling every issue as the framework's config refusal."
  (multiple-value-bind (value issues) (validate-config config)
    (when issues
      (error 'cordis:validation-error :issues issues))
    value))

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

(define-service shell-env-service
    (:documentation
     "Registry (`ctx.shellEnv') for trusted, per-execution `DSH_*' variables.

The namespace is rebuilt for every model shell call: ambient `DSH_*' values are
discarded by the executor, then this registry's current snapshot is injected.
Built-in shell facts remain owned here while plugins can register additional,
enumerable facts with service-scoped disposal.

CONTEXT is the registration context the legacy bridge reports through.
CONTRIBUTORS is the registered contributions by name and KEY-OWNERS the current
owner of each declared key, so a conflict is detectable before the first command.
CONFIGURATION is the row's own config, validated before the harness home is
resolved.  DISPOSERS is the stack every REGISTER contributes to and DEACTIVATE
runs in reverse.")
  ((context :initarg :context :reader shell-env-service-context)
   (configuration :initarg :configuration :initform nil
                  :reader shell-env-service-configuration)
   (contributors :initform (make-hash-table :test #'equal)
                 :reader shell-env-service-contributors)
   (key-owners :initform (make-hash-table :test #'equal)
               :reader shell-env-service-key-owners)
   (dsh-home :initform nil :accessor shell-env-service-dsh-home)
   (disposers :initform '() :accessor shell-env-service-disposers)))

(defmethod initialize-instance :after ((service shell-env-service)
                                       &key &allow-other-keys)
  "Resolve the harness home once, before any contributor can be registered.

The configuration is validated first, so a malformed row leaves no registry
behind: the source plugin's `:config' validator ran before the class was
constructed."
  (let ((config (%resolve-config (shell-env-service-configuration service))))
    (setf (shell-env-service-dsh-home service)
          (resolve-dsh-home (getf config :dsh-home))))
  nil)

(defmethod activate ((service shell-env-service))
  "Start the registry.

The registry owns no registration of its own: contributors are registered by
consumers through SHELL-ENV-REGISTRY-REGISTER, and every disposer those calls
answer is kept on the service so DEACTIVATE withdraws it.  The stack starts empty
here, which is the same contract every native service keeps for the registrations
it does own."
  (setf (shell-env-service-disposers service) '())
  service)

(defmethod deactivate ((service shell-env-service))
  "Withdraw every contributor this service still owns, in reverse order.

A failed ACTIVATE calls this too, so an empty stack is a no-op.  Clearing both
tables afterwards leaves no contribution reachable through a stale reference,
including one installed through the legacy effect-scoped path."
  (dolist (dispose (reverse (shell-env-service-disposers service)))
    (funcall dispose))
  (clrhash (shell-env-service-contributors service))
  (clrhash (shell-env-service-key-owners service))
  (setf (shell-env-service-disposers service) '())
  (values))

(defun %unregister (service contributor)
  "Withdraw exactly CONTRIBUTOR, if it is still the registered one.

The identity check makes the answered disposer safe to call twice and safe after
a replacement registered the same name: an old closure never removes a newer
contribution."
  (let ((name (bash-env-contributor-name contributor)))
    (when (eq (gethash name (shell-env-service-contributors service)) contributor)
      (remhash name (shell-env-service-contributors service))
      (dolist (pair (bash-env-contributor-variables contributor))
        (when (equal (gethash (car pair) (shell-env-service-key-owners service)) name)
          (remhash (car pair) (shell-env-service-key-owners service)))))
    nil))

(defun shell-env-registry-register (registry contributor)
  "Register CONTRIBUTOR, and answer the disposer that unregisters it.

CONTRIBUTOR is `(:NAME … :VARIABLES ALIST :RESOLVE FN)'.  Names and keys are
unique and built-in keys are reserved.  The returned disposer removes exactly
this contribution; the service also keeps it, so DEACTIVATE withdraws whatever is
still registered when the mounting row stops.

Signals EMPTY-CONTRIBUTOR-NAME-ERROR, DUPLICATE-CONTRIBUTOR-ERROR,
INVALID-BASH-ENV-KEY-ERROR, RESERVED-BASH-ENV-KEY-ERROR,
BLANK-VARIABLE-DESCRIPTION-ERROR, or BASH-ENV-KEY-CONFLICT-ERROR."
  (%validate-contributor registry contributor)
  (let ((name (bash-env-contributor-name contributor)))
    (setf (gethash name (shell-env-service-contributors registry)) contributor)
    (dolist (pair (bash-env-contributor-variables contributor))
      (setf (gethash (car pair) (shell-env-service-key-owners registry)) name))
    (let ((dispose (lambda () (%unregister registry contributor))))
      (setf (shell-env-service-disposers registry)
            (append (shell-env-service-disposers registry) (list dispose)))
      dispose)))

(defun shell-env-registry-collect (registry execution)
  "Build the trusted `DSH_*' snapshot for EXECUTION, as an alist.

The registry's built-in facts come first — `DSH_HOME' and `DSH_SHELL' — and
`DSH_SESSION_ID' joins them when EXECUTION states a calling agent.  Every
contributor's current values are then merged in contributor-name order, and the
answer is sorted by variable name.  An entry here can never displace a built-in,
because a contributor cannot own a reserved key.

Signals UNDECLARED-BASH-ENV-KEY-ERROR when a contributor returns a key it never
declared and NON-STRING-BASH-ENV-VALUE-ERROR when a value is not a string."
  (let ((values (list (cons +eikonal.harness.home-env+
                            (shell-env-service-dsh-home registry))
                      (cons +dsh-shell-key+ "1"))))
    (when (member :agent execution)
      (let ((agent (getf execution :agent)))
        (setf values (append values
                             (list (cons +dsh-session-id-key+
                                         (session-header-id
                                          (session-header (agent-session agent)))))))))
    (dolist (name (sort (loop for name being the hash-keys
                                of (shell-env-service-contributors registry)
                              collect name)
                        #'string<))
      (let* ((contributor (gethash name (shell-env-service-contributors registry)))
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
             (shell-env-service-contributors registry))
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
    (when (gethash name (shell-env-service-contributors registry))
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
        (let ((owner (gethash key (shell-env-service-key-owners registry))))
          (when owner
            (error 'bash-env-key-conflict-error
                   :key key :owner owner :contributor name)))))))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge
;;; ---------------------------------------------------------------------------
;;; The legacy package's `shell-env-registry-register', `-collect', and `-list'
;;; are plain functions over these three generic slot accessors, and its REGISTER
;;; also reads the framework's SERVICE-CTX to place its effect.  Specializing all
;;; four here makes the legacy operations work on the object the tree provides
;;; under +SHELL-ENV-SERVICE-NAME+, so a consumer that still imports the legacy
;;; package (NATIVE/TOOL-BASH, and the standard driver's hosted rule) keeps
;;; working unchanged while the row is swapped.  Native consumers call the
;;; functions above instead; both spellings see the same state.  The bridge goes
;;; away with the legacy package.

(defmethod eikonal.harness.shell.shell-env::%contributors
    ((service shell-env-service))
  (shell-env-service-contributors service))

(defmethod eikonal.harness.shell.shell-env::%key-owners
    ((service shell-env-service))
  (shell-env-service-key-owners service))

(defmethod eikonal.harness.shell.shell-env::shell-env-registry-dsh-home
    ((service shell-env-service))
  (shell-env-service-dsh-home service))

(defmethod cordis:service-ctx ((service shell-env-service))
  "The registration context the legacy REGISTER puts its effect on.

This class is not a framework service, so the accessor answers the constructor
argument instead of a framework slot.  The legacy function keeps its
effect-scoped ownership when called through this bridge; the native registration
above owns its disposer instead."
  (shell-env-service-context service))
