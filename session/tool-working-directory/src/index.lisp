;;;; index.lisp --- the model-facing `working_directory' tool
;;;;
;;;; Port of `packages/session/tool-working-directory/src/index.ts'.
;;;;
;;;; The model reads the Session's current directory, or changes it with `cd`.
;;;; Existing shells and running processes keep their own directories, which the
;;;; description says because the model has no other way to learn it.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `apply' is REGISTER-TOOL-WORKING-DIRECTORY
;;;;     The original exports `apply(ctx)'; CL:APPLY cannot be rebound, so the
;;;;     entry point is a named function the plugin calls.
;;;;   An absent `cd' is an absent key
;;;;     `args.cd === undefined' is the second value of JSON-OBJECT-FIELD, not a
;;;;     NIL test: the tool's `cd' is an optional string, and an empty string is a
;;;;     value the service refuses rather than an omission.
;;;;   The execution's agent is required
;;;;     The original throws a bare Error without one; the port's service package
;;;;     owns that refusal so the tool authors no error type of its own.

(in-package #:eikonal.harness.session.tool-working-directory)

;;; ---------------------------------------------------------------------------
;;; Names and the description
;;; ---------------------------------------------------------------------------

(defparameter +tool-name+ "working_directory"
  "The model-facing tool name.
A parameter rather than a constant because SBCL compares a constant's new value
with the old one by EQL when it reloads a fasl, and two equal strings are never EQL.")

(defparameter +description+
  "Read the current working directory, or change it with cd. Relative paths use the current directory. Existing shells and running processes keep their own directories."
  "The tool description the model reads, the original's string verbatim.")

(defparameter +cd-description+
  "Existing directory to enter. Omit to read the current directory."
  "The `cd' parameter's description, the original's string verbatim.")

(defparameter +cwd-description+
  "Current absolute working directory."
  "The output field's description, the original's string verbatim.")

;;; ---------------------------------------------------------------------------
;;; The declared value
;;; ---------------------------------------------------------------------------

(defun %parameters-spec ()
  "The author value-schema DSL's property map for the one optional argument.

The root object is implicit; `cd' is optional, so the model omits it to read."
  (list "cd" (list "type" "string" "description" +cd-description+)))

(defun %output-schema-spec ()
  "The closed object the tool answers: one required absolute `cwd' string."
  (list "type" "object"
        "additionalProperties" nil
        "properties"
        (list "cwd" (list "type" "string" "required" t
                          "description" +cwd-description+))))

;;; ---------------------------------------------------------------------------
;;; The tool body
;;; ---------------------------------------------------------------------------

(defun %execute (service args exec)
  "Read or change the calling Session's directory and answer `cwd'.

The service resolves a relative path against the current directory and refuses a
missing one; this body adds only the agent requirement and the wire projection."
  (let ((agent (getf exec :agent)))
    (unless agent
      (error 'working-directory-agent-required-error))
    (multiple-value-bind (cd present)
        (json-object-field args "cd")
      (let ((directory
              (if present
                  (working-directory-service-set service agent cd
                                                 :signal (getf exec :signal))
                  (working-directory-service-ensure service agent
                                                    :signal (getf exec :signal)))))
        (list "cwd" directory)))))

(defun %definition (service)
  "The registry-ready `working_directory' definition over SERVICE."
  (define-tool
   (list :name +tool-name+
         :description +description+
         :parameters (%parameters-spec)
         :output (list :schema (%output-schema-spec)
                       :render (lambda (args value)
                                 (declare (ignore args))
                                 (vector (list :type :text
                                               :text (nth-value
                                                      0 (json-object-field value "cwd"))))))
         :execute (lambda (args exec) (%execute service args exec)))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(defun register-tool-working-directory (ctx)
  "Register the tool through CTX and answer its definition.

The working-directory service is resolved once, at registration, because the
plugin's injection is what guarantees it exists."
  (let* ((service (cordis:context-get ctx +working-directory-service-name+))
         (definition (%definition service)))
    (tool-runtime-register (cordis:context-get ctx +tool-runtime-service-name+)
                           ctx definition)
    definition))

(cordis:defplugin tool-working-directory
    (:inject (list +tool-runtime-service-name+ +working-directory-service-name+))
    (ctx config)
  "Load the working_directory tool plugin: register the tool.

CONFIG is unused: the tool reads no configuration.  The two injected names are the
tool runtime it registers against and the service it reads or changes the directory
through."
  (declare (ignore config))
  (register-tool-working-directory ctx))
