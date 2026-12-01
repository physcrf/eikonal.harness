;;;; service.lisp --- one owner for each Session's effective directory
;;;;
;;;; Port of `WorkingDirectoryService' from
;;;; `packages/session/working-directory/src/index.ts'.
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

(in-package #:eikonal.harness.session.working-directory)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +working-directory-service-name+ 'working-directory
  "The name the service registers under, as a context key.

A symbol, per this port's convention (see EIKONAL.HARNESS.SHELL.SHELL's service-name
constant): a consumer imports the name instead of each spelling it with a string.")

(alexandria:define-constant +working-directory-context-name+ "working-directory:current"
  :test #'equalp
  :documentation "The runtime-context contribution's name, the original's string verbatim.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :default-directory (schemastery:schema-string)))
  "The plugin's configuration shape: the optional absolute fallback directory.

An absent value is meaningful and is not defaulted here; the constructor resolves
it to the launch directory, as `process.cwd()' does upstream.")

(defun validate-config (config)
  "Validate CONFIG and answer `(VALUES RESOLVED NIL)', or `(VALUES NIL ISSUES)'.

A stated `defaultDirectory' must be absolute; an absent one is kept absent so the
constructor can tell it from a stated value.  The check is the original's
`isAbsolute' refusal, moved from the constructor into the Loader's validator so a
bad composition row fails before an instance exists."
  (multiple-value-bind (value issues) (schemastery:schema-validate +config-schema+ config)
    (if issues
        (values nil issues)
        (let ((directory (getf value :default-directory)))
          (if (or (null directory) (absolute-path-p directory))
              (values value nil)
              (values nil
                      (list (list "defaultDirectory must be absolute"
                                  (list :default-directory)))))))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(cordis:defservice working-directory-service (cordis:service)
    ((default-directory :initform nil :accessor working-directory-service-default-directory)
     (projections :initform nil :accessor %projections)
     ;; 0.2.1-rc.3: the registration's retained reader, so the service does not ask
     ;; the registry for a key another plugin may own.
     (projection-handle :initform nil :accessor %projection-handle)
     (filesystem :initform nil :accessor %filesystem))
  :provide +working-directory-service-name+
  :inject (list +fs-service-name+
                +session-projections-service-name+
                +system-prompt-service-name+)
  :config #'validate-config
  :documentation
  "One owner for each Session's effective directory, registered as `working-directory'.

SET validates and commits an explicit change, ENSURE validates the current value
and restores the original project when the selected directory disappeared, and GET
reads the committed value without filesystem I/O.  The value is durable through the
`workingDirectory' projection and appears to the model as required runtime context;
existing processes and permission grants are never retargeted.

The three injected services are the filesystem the path is validated against, the
projection registry the value is folded into, and the prompt registry the current
value is published through.")

(defmethod initialize-instance :after ((service working-directory-service)
                                       &key &allow-other-keys)
  "Resolve the fallback directory and install the projection and context units.

Both registrations are effects on the service's own context, so disposing the
service removes them with it.  The fallback is the configured absolute directory or
the launch directory; either spelling is normalized without a trailing slash, which
is what the model-facing text and the stored value carry."
  (let* ((ctx (cordis:service-ctx service))
         (configured (getf (cordis:service-config service) :default-directory)))
    (setf (working-directory-service-default-directory service)
          (if configured
              (%strip-trailing-slashes configured)
              (%current-directory))
          (%filesystem service) (cordis:context-get ctx +fs-service-name+)
          (%projections service)
          (cordis:context-get ctx +session-projections-service-name+))
    (setf (%projection-handle service)
          (session-projection-registry-register
           (%projections service) ctx (working-directory-projection-definition)))
    (let ((prompts (cordis:context-get ctx +system-prompt-service-name+)))
      (system-prompt-context
       prompts ctx
       (list :name +working-directory-context-name+
             :order (system-prompt-get-context-order prompts :working-directory)
             :text (lambda (context) (%context-text service context))))))
  nil)

;;; ---------------------------------------------------------------------------
;;; Reading and writing
;;; ---------------------------------------------------------------------------

(defun working-directory-service-get (service session)
  "SESSION's effective absolute directory, without filesystem I/O.

The committed projection value, or the deployment fallback when the Session has no
recorded directory yet.  A Session created in a directory is seeded from its
header, so the fallback is reached only by a Session with no project at all."
  (or (projection-handle-state-of (%projection-handle service) session)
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
  (projection-handle-state-of (%projection-handle service) session))

(defun %directory-exists-p (service path signal)
  "Whether PATH names an existing directory, without canonicalizing it."
  (let* ((target (file-system-resolve (%filesystem service) path :signal signal))
         (info (file-system-stat (%filesystem service) target signal)))
    (%check-aborted signal)
    (and info (eq (getf info :type) :directory))))

(defun %directory (service path cwd signal)
  "PATH resolved against CWD, requiring an existing directory, canonicalized.

Answers the backend's process path, which is the canonical absolute spelling later
operations and the model both see.  A file, a missing path, and a path naming a
special file all refuse with WORKING-DIRECTORY-NOT-FOUND-ERROR carrying the
caller's spelling."
  (let* ((target (file-system-resolve (%filesystem service) path :cwd cwd :signal signal))
         (info (file-system-stat (%filesystem service) target signal)))
    (%check-aborted signal)
    (unless (and info (eq (getf info :type) :directory))
      (error 'working-directory-not-found-error :path path))
    (file-system-process-path (%filesystem service) target)))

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
            (cordis:logger-warn
             (cordis:context-logger (cordis:service-ctx service))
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
