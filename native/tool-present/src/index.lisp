;;;; index.lisp --- the scoped present delivery tool
;;;;
;;;; Port of `packages/deliverables/tool-present/src/index.ts' and its type-only
;;;; `types.ts'.  The tool declares existing filesystem files as final
;;;; deliverables in their owning Session: it validates each path through the
;;;; filesystem seam without ever reading or copying a byte, and appends one
;;;; `deliverables/presented' Session event carrying the call id and the declared
;;;; files — but only after the tool result has committed successfully.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `types.ts' is folded into this file
;;;;     `PresentedFile' is an interface with no runtime presence, so a declared
;;;;     file is the string-keyed wire plist this port's value model spells an
;;;;     object with, and the `SessionEventMap' augmentation — which exists only
;;;;     to type the `deliverables/presented' payload — has no counterpart.  The
;;;;     event type is already one of EIKONAL.HARNESS.CORE.SESSION's known types.
;;;;
;;;;   `ToolCallId' is not a brand
;;;;     `ToolCallId' is a compile-time phantom from `@deepseek-ai/dsh-llm/brand';
;;;;     this port does not port brands, so a call id is an ordinary string in
;;;;     every signature, exactly as EIKONAL.HARNESS.JOBS.JOBS records for `JobId'.
;;;;
;;;;   The plugin is a DEFPLUGIN function
;;;;     `export const name', `export const inject', `export const Config', and
;;;;     `apply(ctx, config)' are one Cordis plugin here.  CORDIS:DEFPLUGIN
;;;;     registers the metadata on the function's name symbol, and the inject
;;;;     list is read at load time.
;;;;
;;;;   Defaults are materialized on the entry path
;;;;     `Config' fills the defaulted `maxFiles' before `apply'.  The port keeps
;;;;     that schema, and APPLY-TOOL-PRESENT also reads the field with its
;;;;     default, so a direct call that skips the schema still gets a complete
;;;;     configuration — the same belt-and-braces EIKONAL.HARNESS.WEB.TOOL-WEB records.
;;;;
;;;;   Execution is synchronous
;;;;     Every `await' is a plain call, so the filesystem primitives answer their
;;;;     values directly and the projection registry's state reader returns the
;;;;     boundary rather than a promise.
;;;;
;;;;   The pending bookkeeping is an EQ hash table
;;;;     `pending' is a `WeakMap' keyed by the tool execution.  The registry
;;;;     keeps the execution's identity while it runs, so a weak EQ hash table is
;;;;     the same structure: an execution nobody else holds is collectable, and
;;;;     the `tools/result' observer finds the entry by identity.
;;;;
;;;;   The open-turn read answers two values
;;;;     `ctx.sessionProjections.stateOf(..., 'turnBoundary')' answers
;;;;     `undefined' for an unregistered key and a state otherwise.  The port's
;;;;     reader answers `(VALUES STATE REGISTERED-P)', so the two are told apart,
;;;;     and the unopened/closed marker — `openTurnStartSeq === null' — is NIL.
;;;;
;;;;   A plain `Error' is a named condition, and `FsError' is the seam's own
;;;;     See ERRORS.LISP: the per-call refusals become a harness.error subclass,
;;;;     while the missing-file failure is EIKONAL.HARNESS.NATIVE.FS's FS-ERROR built by
;;;;     MAKE-FS-ERROR with +FS-NOT-FOUND-CODE+, which is the class and code the
;;;;     original's `FsError' names.

(in-package #:eikonal.harness.native.tool-present)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-present-name+ "tool-present"
  :test #'equalp
  :documentation "The plugin's registered name, as the original's `name' export spells it.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +present-tool-name+ "present"
  :test #'equalp
  :documentation "The model-facing tool this plugin registers.")

(alexandria:define-constant +default-max-files+ 8
  :test #'equalp
  :documentation "Default cap on the files one `present' call may declare.")

(defparameter +tool-present-inject+
  (list +tool-runtime-service-name+
        +fs-service-name+
        +agents-service-name+)
  "The services the delivery tool requires, in the original's order.

A list rather than a vector: the inject resolver reads a list as service names.
The filesystem seam's name is a string because EIKONAL.HARNESS.NATIVE.FS registers it as one.")

(defparameter +present-description+
  (concatenate 'string
               "Declare existing files accessible through the Session filesystem as final deliverables. "
               "When a file you create or update is an output the user asked to receive, you must call present after writing it and before your final response, including files created through Bash or code execution. "
               "Mentioning its path in your reply does not replace this call. The files must already exist. "
               "The user opens the current source files; their contents are not copied or preserved.")
  "The `present' description, verbatim from the original.")

(alexandria:define-constant +path-parameter-description+ "Path of an existing regular file. Relative paths use the Session working directory."
  :test #'equalp
  :documentation "The `path' parameter's model-facing text, verbatim.")

(alexandria:define-constant +description-parameter-description+ "Brief description for the user."
  :test #'equalp
  :documentation "The `description' parameter's model-facing text, verbatim.")

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page #\Vt)
  :test #'equalp
  :documentation "The characters `String.prototype.trim' strips on the ASCII side.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :max-files
         (schemastery:schema-default (schemastery:schema-number)
                                     +default-max-files+)))
  "The plugin's configuration shape: the per-call file bound.

The schema states the shape and the default only.  A count that is not a positive
integer is refused by APPLY-TOOL-PRESENT with TOOL-PRESENT-CONFIG-ERROR, a
condition a caller can route on, rather than by the schema with a generic
validation error.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun %config-field (config key default)
  "CONFIG's KEY, or DEFAULT when CONFIG omits it.

Presence, not truth, decides: a stated zero must reach the positive-integer check
rather than collapse into the default."
  (if (and (listp config) (member key config)) (getf config key) default))

;;; ---------------------------------------------------------------------------
;;; Reading an argument and a value
;;; ---------------------------------------------------------------------------

(defun %field (object name)
  "NAME's value in the string-keyed wire OBJECT, or NIL when absent."
  (json-object-field object name))

(defun %trim (text)
  "TEXT without leading or trailing whitespace, the original's `.trim()'."
  (string-trim +whitespace+ text))

;;; ---------------------------------------------------------------------------
;;; The tool's schemas
;;; ---------------------------------------------------------------------------

(defun %parameters-spec ()
  "The `present' argument contract, as the author value-schema DSL spells it."
  (list "files"
        (list "type" "array" "required" t
              "items" (list "type" "object"
                            "additionalProperties" nil
                            "properties"
                            (list "path" (list "type" "string" "required" t
                                               "description" +path-parameter-description+)
                                  "description" (list "type" "string"
                                                      "description"
                                                      +description-parameter-description+))))))

(defun %output-schema ()
  "The `present' output contract, as the author value-schema DSL spells it."
  (list "type" "object"
        "additionalProperties" nil
        "properties"
        (list "turn" (list "type" "integer" "required" t)
              "files" (list "type" "array" "required" t
                            "items" (list "type" "object"
                                          "additionalProperties" nil
                                          "properties"
                                          (list "path" (list "type" "string" "required" t)
                                                "description" (list "type" "string")))))))

(defun %render-presented-files (value)
  "The model-facing text for a successful `present' value."
  (format nil "~{~a~^~%~}"
          (loop for file across (%field value "files")
                collect (format nil "Presented ~a" (%field file "path")))))

(defun %presented-file (file)
  "FILE copied into the value model, its optional description kept only if stated.

`{ ...file }' copies the object's own members, so an absent description stays
absent rather than becoming a stated null."
  (multiple-value-bind (description stated) (json-object-field file "description")
    (append (list "path" (%field file "path"))
            (when stated (list "description" description)))))

;;; ---------------------------------------------------------------------------
;;; Cancellation
;;; ---------------------------------------------------------------------------

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when SIGNAL has already aborted, as the original does.

A condition reason is re-signalled whole; any other reason is carried by
TOOL-PRESENT-ABORTED-ERROR, the sibling tool-skill's reading."
  (when (and signal (abort-signal-aborted-p signal))
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition)
          (error reason)
          (error 'tool-present-aborted-error :reason (princ-to-string reason))))))

;;; ---------------------------------------------------------------------------
;;; The tool's body
;;; ---------------------------------------------------------------------------

(defun %execute-present (services pending max-files args exec)
  "Validate the declared files and stage one delivery for EXEC.

Nothing is read: each path is probed for existence and type through the filesystem
seam, and the delivery is staged in PENDING until the `tools/result' observer
sees the committed outcome."
  (let ((agent (execution-agent exec))
        (signal (execution-signal exec)))
    (unless agent
      (error 'tool-present-invalid-argument-error
             :message "present requires an agent Session"))
    (let* ((session (agent-session agent))
           ;; 0.2.1-rc.3: the agent registry owns turn state; the tool asks it
           ;; instead of reading a projection key another plugin owns.
           (agents (getf services :agents))
           (boundary (agent-registry-turn-boundary-of agents session)))
      ;; An unregistered projection answers no boundary; an open turn is a
      ;; recorded start sequence, and a closed or unopened one is NIL.
      (unless (and boundary (not (null (getf boundary :open-turn-start-seq))))
        (error 'tool-present-invalid-argument-error
               :message "present requires an open turn"))
      (let ((files (%field args "files")))
        (unless (and (vectorp files)
                     (plusp (length files))
                     (<= (length files) max-files))
          (error 'tool-present-invalid-argument-error
                 :message (format nil "present accepts 1 to ~d files" max-files)))
        (let ((cwd (session-header-cwd (session-header session))))
          (unless cwd
            (error 'tool-present-invalid-argument-error
                   :message "present requires a workspace"))
          (let ((fs (getf services :fs))
                (accepted '()))
            (loop for file across files
                  do (let ((path (%field file "path")))
                       (when (or (not (stringp path)) (zerop (length (%trim path))))
                         (error 'tool-present-invalid-argument-error
                                :message "present requires a non-empty file path"))
                       ;; The final component is probed without following it, so a
                       ;; symlink is refused before resolution follows it.
                       (let ((entry (file-system-lstat fs path :cwd cwd :signal signal)))
                         (when (and entry (not (eq :file (fs-path-info-type entry))))
                           (error 'tool-present-invalid-argument-error
                                  :message (format nil "Cannot present ~a: not a regular file"
                                                   path))))
                       (let ((info (file-system-stat
                                    fs
                                    (file-system-resolve fs path :cwd cwd :signal signal)
                                    signal)))
                         (unless info
                           (error (make-fs-error
                                   (format nil "Cannot present ~a: file not found. Check the path, create the file if needed, and retry."
                                           path)
                                   +fs-not-found-code+)))
                         (unless (eq :file (fs-info-type info))
                           (error 'tool-present-invalid-argument-error
                                  :message (format nil "Cannot present ~a: not a regular file"
                                                   path))))
                       (setf accepted (append accepted (list (%presented-file file))))))
            (%throw-if-aborted signal)
            (let ((turn (getf boundary :last-turn))
                  (value-files (coerce accepted 'vector)))
              (setf (gethash (execution-token exec) pending)
                    (list :session session :turn turn :files value-files))
              (list "turn" turn "files" value-files))))))))

(define-tool present
    (:name +present-tool-name+
     :slots ((services) (pending) (max-files)))
  ()
  (%execute-present (present-tool-services tool)
                    (present-tool-pending tool)
                    (present-tool-max-files tool)
                    (tool-argument-raw args)
                    exec))

(defun present-tool-definition (services pending max-files)
  "Build the registry-ready `present' definition bound to CTX and PENDING."
  (tool-definition-plist
   (make-present-tool
    :services services
    :pending pending
    :max-files max-files
    :name +present-tool-name+
    :description +present-description+
    :parameters (%parameters-spec)
    :output (list :schema (%output-schema)
                  :render (lambda (args value)
                            (declare (ignore args))
                            (vector (list :type :text
                                          :text (%render-presented-files value))))))))

;;; ---------------------------------------------------------------------------
;;; Committing a staged delivery
;;; ---------------------------------------------------------------------------

(defun %record-delivery (pending exec result)
  "Append EXEC's staged delivery when its committed RESULT succeeded.

The entry is dropped on every result, so a failed or blocked call leaves nothing
behind even though the body staged a delivery before the pipeline decided."
  (let* ((execution (execution-from-plist exec))
         (token (execution-token execution))
         (delivery (gethash token pending)))
    (remhash token pending)
    (when (and delivery (not (getf result :is-error)))
      (session-append (getf delivery :session)
                      :deliverables/presented
                      (list :turn (getf delivery :turn)
                            :call-id (execution-call-id execution)
                            :files (getf delivery :files)))))
  nil)

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(defun apply-tool-present (ctx services pending config)
  "Register the `present' tool and its delivery recorder; answer the disposers.

PENDING is the instance's staging table and the `tools/result' observer is an
effect of CTX, so both are per service instance: an ancestor mount and an
agent-scoped mount each stage and commit their own calls."
  (let ((max-files (%config-field config :max-files +default-max-files+)))
    (unless (and (integerp max-files) (plusp max-files))
      (error 'tool-present-config-error
             :message "present requires a positive integer maxFiles"))
    (list
     (tool-runtime-register (getf services :tools) ctx
                            (present-tool-definition services pending max-files))
     (cordis:context-on ctx 'tools/result
                        (lambda (exec result)
                          (%record-delivery pending exec result))))))

(define-service present-tool-service
    (:documentation
     "The model-facing `present' tool and its delivery recorder.

CONTEXT is the registration context; SERVICES is a plist of the tool registry,
filesystem, and agent registry instances the body reads; PENDING is this
instance's staging table.")
  ((context :initarg :context :reader present-tool-service-context)
   (services :initarg :services :reader present-tool-service-services)
   (configuration :initarg :configuration :reader present-tool-service-configuration)
   (pending :initform (make-hash-table :test #'eq) :reader present-tool-service-pending)
   (disposers :initform '() :accessor present-tool-service-disposers)))

(defmethod activate ((service present-tool-service))
  (setf (present-tool-service-disposers service)
        (apply-tool-present (present-tool-service-context service)
                            (present-tool-service-services service)
                            (present-tool-service-pending service)
                            (present-tool-service-configuration service)))
  service)

(defmethod deactivate ((service present-tool-service))
  (dolist (dispose (reverse (present-tool-service-disposers service)))
    (funcall dispose))
  (setf (present-tool-service-disposers service) '())
  (values))
