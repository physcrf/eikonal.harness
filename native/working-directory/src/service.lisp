;;;; service.lisp --- one owner for each Session's effective directory
;;;;
;;;; Port of `WorkingDirectoryService' from
;;;; `packages/session/working-directory/src/index.ts', and of the Cordis service
;;;; shape into a native one.
;;;;
;;;; The service changes one Session's directory while existing processes and
;;;; sandbox grants keep theirs, publishes the current value as required runtime
;;;; context, and injects one user-role notice per committed change.  The header
;;;; keeps the original project directory for the life of the Session; the value
;;;; lives in the `workingDirectory' projection.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Every operation is synchronous
;;;;     `set', `ensure', and `directory' are `async' upstream because the
;;;;     filesystem seam is; every call here is synchronous, so there is no
;;;;     promise, and the per-Session `pending' chain that serializes overlapping
;;;;     changes has nothing to interleave.  The lifecycle AbortController that
;;;;     refused work after disposal is likewise unnecessary: a disposed service
;;;;     has already unwound the context that resolves it.  Both removals are
;;;;     stated here rather than reproduced as machinery with no user.
;;;;
;;;;   The cancellation check happens before each filesystem step
;;;;     Upstream rethrows the caller's abort reason through the signal; here
;;;;     CHECK-ABORTED raises WORKING-DIRECTORY-ABORTED-ERROR carrying that reason.
;;;;     A mid-flight filesystem operation cannot be interrupted in this port, so
;;;;     the checks bracket the operation rather than cancelling inside it.
;;;;
;;;;   The prompt contribution is rederived during assembly
;;;;     Upstream registers a context whose text function reads the projection and
;;;;     a prepended `system-prompt/assemble' listener that calls `ensure' first.
;;;;     The text function here calls `ensure' itself, which is the same order of
;;;;     effects — validate or recover, then render the current value — with one
;;;;     registration instead of two.
;;;;
;;;;   Settings and the Remote face are not ported
;;;;     The original reads `defaultDirectory' from its own Config and exposes the
;;;;     service through Typert Remote for the Web client; this port carries neither
;;;;     a client nor that transport, so the constructor knob is the whole
;;;;     configuration.
;;;;
;;;;   The plugin tail is a native service
;;;;     `cordis:defservice' with an `:inject' list and a `CONFIG' validator
;;;;     becomes WORKING-DIRECTORY-SERVICE.  The filesystem, the projection
;;;;     registry, the prompt registry, the registration context, and the host's
;;;;     warning sink are constructor arguments, so no body resolves a service
;;;;     through `cordis:context-get'.  ACTIVATE resolves the configuration first,
;;;;     then registers the projection unit and the runtime-context contribution,
;;;;     keeping every disposer; DEACTIVATE runs them in reverse.  The plugin's
;;;;     two registrations were effects on its own fiber; storing the same
;;;;     disposers here is what makes the native lifetime equivalent.
;;;;
;;;;   The legacy operations keep working on this class
;;;;     The legacy package's `get', `set', and `ensure' are plain functions over
;;;;     four generic slot accessors.  The compatibility methods at the end of
;;;;     this file specialize those accessors on this class, so a consumer that
;;;;     still imports the legacy functions can call them with the object the tree
;;;;     provides under +WORKING-DIRECTORY-SERVICE-NAME+ and see no difference.
;;;;     Native consumers call the functions defined here, which are the same
;;;;     operations on the native slots; the native spelling raises the native
;;;;     conditions, while the legacy spelling raises the legacy package's, which
;;;;     its existing callers already handle.  The bridge goes away with the legacy
;;;;     package.

(in-package #:eikonal.harness.native.working-directory)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +working-directory-context-name+ "working-directory:current"
  :test #'equalp
  :documentation "The runtime-context contribution's name, the original's string verbatim.")

(alexandria:define-constant +working-directory-inject+
    (list +fs-service-name+
          +session-projections-service-name+
          +system-prompt-service-name+)
  :test #'equalp
  :documentation "The services the original plugin injected, in its own order.

The native service takes the three instances as constructor arguments; this
constant is the row's `:inject' and hosted-rule spelling.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :default-directory (schemastery:schema-string)))
  "The plugin's configuration shape: the optional absolute fallback directory.

An absent value is meaningful and is not defaulted here; the service resolves it
to the launch directory, as `process.cwd()' does upstream.")

(defun validate-config (config)
  "Validate CONFIG and answer `(VALUES RESOLVED NIL)', or `(VALUES NIL ISSUES)'.

A stated `defaultDirectory' must be absolute; an absent one is kept absent so the
service can tell it from a stated value.  The check is the original's
`isAbsolute' refusal, kept in the validator so a bad composition row is refused
before the service registers anything."
  (multiple-value-bind (value issues) (schemastery:schema-validate +config-schema+ config)
    (if issues
        (values nil issues)
        (let ((directory (getf value :default-directory)))
          (if (or (null directory) (absolute-path-p directory))
              (values value nil)
              (values nil
                      (list (list "defaultDirectory must be absolute"
                                  (list :default-directory)))))))))

(defun %resolve-config (config)
  "Validate CONFIG, re-signalling every issue as the framework's config refusal."
  (multiple-value-bind (value issues) (validate-config config)
    (when issues
      (error 'cordis:validation-error :issues issues))
    value))

(defun %default-directory (resolved)
  "The fallback directory RESOLVED names, or the launch directory.

Either spelling is normalized without a trailing slash, which is what the
model-facing text and the stored value carry."
  (let ((configured (getf resolved :default-directory)))
    (if configured
        (%strip-trailing-slashes configured)
        (%current-directory))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service working-directory-service
    (:documentation
     "One owner for each Session's effective directory, registered as `working-directory'.

SET validates and commits an explicit change, ENSURE validates the current value
and restores the original project when the selected directory disappeared, and GET
reads the committed value without filesystem I/O.  The value is durable through the
`workingDirectory' projection and appears to the model as required runtime context;
existing processes and permission grants are never retargeted.

CONTEXT owns the two registrations.  FILESYSTEM is the backend the path is
validated against, PROJECTIONS the registry the value is folded into, PROMPTS the
registry the current value is published through, and WARN the host's warning sink
for a notice that could not be queued.  CONFIGURATION is the row's own config, so
the deployment fallback travels as data.")
  ((default-directory :initform nil
                      :accessor working-directory-service-default-directory)
   (projections :initarg :projections
                :reader working-directory-service-projections)
   (projection-handle :initform nil
                      :accessor working-directory-service-projection-handle)
   (filesystem :initarg :filesystem
               :reader working-directory-service-filesystem)
   (context :initarg :context :reader working-directory-service-context)
   (prompts :initarg :prompts
            :reader working-directory-service-prompts)
   (configuration :initarg :configuration :initform nil
                  :reader working-directory-service-configuration)
   (warn :initarg :warn
         :reader working-directory-service-warn)
   (disposers :initform '()
              :accessor working-directory-service-disposers)))

(defmethod activate ((service working-directory-service))
  "Resolve the fallback, then install the projection and context units.

The configuration is resolved before any registration, so a relative
`defaultDirectory' leaves the registry and the prompt layer untouched.  The
projection's disposer is kept from the moment the unit registers, so a prompt
registration that fails half way still withdraws it through DEACTIVATE."
  (let* ((context (working-directory-service-context service))
         (resolved (%resolve-config
                    (working-directory-service-configuration service))))
    (setf (working-directory-service-default-directory service)
          (%default-directory resolved))
    (let ((handle
            (session-projection-registry-register
             (working-directory-service-projections service)
             context
             (working-directory-projection-definition))))
      (setf (working-directory-service-projection-handle service) handle
            (working-directory-service-disposers service)
            (list (lambda () (projection-handle-dispose handle))))
      (handler-case
          (let ((prompt-disposer
                  (system-prompt-context
                   (working-directory-service-prompts service)
                   context
                   (list :name +working-directory-context-name+
                         :order (system-prompt-get-context-order
                                 (working-directory-service-prompts service)
                                 :working-directory)
                         :text (lambda (assemble-context)
                                 (%context-text service assemble-context))))))
            ;; Registration order is projection then prompt, so reverse teardown
            ;; withdraws the prompt first, exactly as the plugin's fiber effects
            ;; unwound.
            (setf (working-directory-service-disposers service)
                  (append (working-directory-service-disposers service)
                          (list prompt-disposer)))
            service)
        (error (condition)
          (deactivate service)
          (error condition))))))

(defmethod deactivate ((service working-directory-service))
  "Withdraw the prompt contribution and release the projection unit.

A failed ACTIVATE calls this too, so every step is safe after a partial start: a
missing handle and an already-disposed registration are both harmless."
  (dolist (dispose (reverse (working-directory-service-disposers service)))
    (funcall dispose))
  (setf (working-directory-service-disposers service) '()
        (working-directory-service-projection-handle service) nil)
  (values))

;;; ---------------------------------------------------------------------------
;;; Reading and writing
;;; ---------------------------------------------------------------------------

(defun working-directory-service-get (service session)
  "SESSION's effective absolute directory, without filesystem I/O.

The committed projection value, or the deployment fallback when the Session has no
recorded directory yet.  A Session created in a directory is seeded from its
header, so the fallback is reached only by a Session with no project at all."
  (or (projection-handle-state-of
       (working-directory-service-projection-handle service) session)
      (working-directory-service-default-directory service)))

(defun working-directory-service-set (service agent path &key signal)
  "Change AGENT's Session directory to PATH and answer the canonical directory.

PATH is absolute or relative to the current directory.  The requested path is
resolved and must name an existing directory; the change commits before this
answers, and the model receives one transition notice.  Existing processes and
sandbox grants keep their own directories."
  (%check-aborted signal)
  (%assert-agent-active agent)
  (when (zerop (length path))
    (error 'working-directory-empty-path-error))
  (let* ((session (agent-session agent))
         (directory (%directory service path
                                (working-directory-service-get service session)
                                signal)))
    (%commit service agent directory nil signal)
    directory))

(defun working-directory-service-ensure (service agent &key signal)
  "Validate AGENT's current directory and answer it, restoring the original project
when the selected directory disappeared.

The first successful call on a Session with no recorded value commits that value, so
a later recovery has a previous directory to name.  A missing current directory
resolves the header's original project (or the deployment fallback) and commits the
recovery with its own notice.  When both are unavailable, the not-found condition
names the original, and an explicit SET is the caller's recovery path."
  (%check-aborted signal)
  (%assert-agent-active agent)
  (let* ((session (agent-session agent))
         (current (working-directory-service-get service session)))
    (if (%directory-exists-p service current signal)
        (progn
          (unless (%recorded-p service session)
            (session-append session :working-directory/change (list :cwd current)))
          current)
        (let ((original (or (session-header-cwd (session-header session))
                            (working-directory-service-default-directory service))))
          (let ((restored (%directory service original original signal)))
            (%commit service agent restored t signal)
            restored)))))

;;; ---------------------------------------------------------------------------
;;; The pieces a change is made of
;;; ---------------------------------------------------------------------------

(defun %recorded-p (service session)
  "Whether SESSION has a non-null committed working-directory value.

The null state is what a Session with no recorded project starts from, and the
original treats it exactly like an absent value: the first validation commits it.
An empty string is not a legal state, so a truthy answer is the path itself."
  (projection-handle-state-of
   (working-directory-service-projection-handle service) session))

(defun %directory-exists-p (service path signal)
  "Whether PATH names an existing directory, without canonicalizing it."
  (let* ((target (file-system-resolve
                  (working-directory-service-filesystem service)
                  path :signal signal))
         (info (file-system-stat
                (working-directory-service-filesystem service) target signal)))
    (%check-aborted signal)
    (and info (eq (getf info :type) :directory))))

(defun %directory (service path cwd signal)
  "PATH resolved against CWD, requiring an existing directory, canonicalized.

Answers the backend's process path, which is the canonical absolute spelling later
operations and the model both see.  A file, a missing path, and a path naming a
special file all refuse with WORKING-DIRECTORY-NOT-FOUND-ERROR carrying the
caller's spelling."
  (let* ((target (file-system-resolve
                  (working-directory-service-filesystem service)
                  path :cwd cwd :signal signal))
         (info (file-system-stat
                (working-directory-service-filesystem service) target signal)))
    (%check-aborted signal)
    (unless (and info (eq (getf info :type) :directory))
      (error 'working-directory-not-found-error :path path))
    (file-system-process-path
     (working-directory-service-filesystem service) target)))

(defun %warn (service control &rest arguments)
  "Report CONTROL through SERVICE's injected warning sink.

The original logs through its plugin context's logger; the native service takes
the host's sink as a required constructor argument so it names no cordis symbol."
  (apply (working-directory-service-warn service) control arguments))

(defun %commit (service agent directory recovered signal)
  "Commit DIRECTORY for AGENT's Session and queue its transition notice.

An unchanged directory commits nothing and injects nothing.  A notice failure after
the event committed is warned, not reverted: the durable value is authoritative and
the next request still receives it as context."
  (%check-aborted signal)
  (%assert-agent-active agent)
  (let* ((session (agent-session agent))
         (previous (working-directory-service-get service session)))
    (unless (equal previous directory)
      (session-append session :working-directory/change (list :cwd directory))
      (let ((notice
              (make-user-message
               (vector (list :type :text
                             :text
                             (if recovered
                                 (format nil
                                         "The working directory ~a is unavailable. The working directory is now ~a."
                                         (%json-quote previous) (%json-quote directory))
                                 (format nil
                                         "The working directory changed from ~a to ~a."
                                         (%json-quote previous) (%json-quote directory)))))
               (list :kind :working-directory))))
        (handler-case
            (agent-inject agent notice)
          (error (condition)
            (%warn service
                   "working-directory: committed ~a, but could not queue its notice: ~a"
                   (%json-quote directory) condition)))))
    (values)))

(defun %context-text (service context)
  "The required runtime-context contribution for one assembly.

An agentless assembly contributes nothing.  Otherwise ENSURE runs first, so a
directory that disappeared between requests is recovered before the value is
rendered, and the text names the committed absolute directory."
  (let ((agent (getf context :agent)))
    (if (null agent)
        ""
        (let ((directory (working-directory-service-ensure
                          service agent :signal (getf context :signal))))
          (format nil "Current working directory: ~a." (%json-quote directory))))))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge
;;; ---------------------------------------------------------------------------
;;; The legacy package's `get', `set', and `ensure' are plain functions over
;;; these accessors (two exported, two internal).  Specializing them here makes
;;; the legacy operations work on the object the tree provides under the shared
;;; service name, so consumers keep working unchanged while the row is swapped.
;;; Native consumers call the functions above instead; both spellings see the
;;; same state.

(defmethod eikonal.harness.session.working-directory:working-directory-service-default-directory
    ((service working-directory-service))
  (working-directory-service-default-directory service))

(defmethod eikonal.harness.session.working-directory::%projection-handle
    ((service working-directory-service))
  (working-directory-service-projection-handle service))

(defmethod eikonal.harness.session.working-directory::%filesystem
    ((service working-directory-service))
  (working-directory-service-filesystem service))

(defmethod eikonal.harness.session.working-directory::%projections
    ((service working-directory-service))
  (working-directory-service-projections service))

(defmethod cordis:service-ctx ((service working-directory-service))
  "The registration context, so the legacy %COMMIT warning path can log through it.

The legacy function reads its logger from the service's context; this class is not
a framework service, so the accessor is specialized to answer the constructor
argument instead."
  (working-directory-service-context service))
