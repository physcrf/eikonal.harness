;;;; index.lisp --- the filesystem tool suite native service
;;;;
;;;; Port of `fs/tool-fs/src/index.ts'.  Model-facing read, read_image, write, and
;;;; edit tools over the injected filesystem.  This package owns schemas,
;;;; validation, read windows, formatting, and observation events, never a
;;;; concrete provider.  An optional event policy supplies mutation guards;
;;;; without one the tools use unconditional provider calls.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The config schema is SCHEMA-OBJECT, and the plugin tail is a native service
;;;;     `export const name', `inject', `Config', and `apply' become TOOL-FS-SERVICE:
;;;;     the tool registry, the prompt registry, the filesystem, the
;;;;     working-directory service, and the optional attachment store,
;;;;     sandbox-policy resolver, approval service, and llm runtime are
;;;;     constructor arguments, and the registration context is the instance's own
;;;;     slot, so no tool body resolves a service through `cordis:context-get'.
;;;;     ACTIVATE resolves the configuration, registers the enabled tools and their
;;;;     guidance, and keeps every disposer; DEACTIVATE withdraws them in reverse.
;;;;     Every cap declares the default the original declares.
;;;;   `apply' is REGISTER-TOOL-FS
;;;;     `apply' is CL:APPLY, which the package lock forbids rebinding, so the
;;;;     entry point is REGISTER-TOOL-FS; the service calls the same function.
;;;;   `read_image' keeps its composition-conditional registration
;;;;     `ctx.inject(['attachments'], …)' registered the tool only while a durable
;;;;     attachment store was mounted.  The native service receives the store as a
;;;;     constructor argument and registers the tool only when the deployment both
;;;;     enables it and supplies a store.  Its execute body keeps the defensive
;;;;     re-check for a direct caller.
;;;;   The positive-integer check refuses a float spelling
;;;;     `Number.isInteger(1.0)' is true in JavaScript; this port's check is
;;;;     INTEGERP, so a JSON number spelled `30000.0' would be refused.  No decimal
;;;;     spelling of a read cap appears in a deployment config.

(in-package #:eikonal.harness.native.tool-fs)

;;; ---------------------------------------------------------------------------
;;; The configuration
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :read-limit (schemastery:schema-default (schemastery:schema-number)
                                                 +read-limit+)
         :read-max-line-length
         (schemastery:schema-default (schemastery:schema-number)
                                     +read-max-line-length+)
         :read-max-bytes (schemastery:schema-default (schemastery:schema-number)
                                                     +read-max-bytes+)
         :read-stream-min-size
         (schemastery:schema-default (schemastery:schema-number)
                                     +stream-min-size+)
         ;; The four switches: a stated NIL removes the tool, its guidance, and its
         ;; schema together.
         :read (schemastery:schema-default (schemastery:schema-boolean) t)
         :read-image (schemastery:schema-default (schemastery:schema-boolean) t)
         :write (schemastery:schema-default (schemastery:schema-boolean) t)
         :edit (schemastery:schema-default (schemastery:schema-boolean) t)
         ;; Opt-in, as the shipped compositions keep it: the tool is present only
         ;; when a deployment states it.
         :apply-patch (schemastery:schema-default (schemastery:schema-boolean) nil)))
  "The service's configuration shape.

Every cap declares the default the original declares, so an omitted key resolves
to the same value and an explicit one stands — including a stated zero, which the
positive-integer assertion then refuses.")

(defun check-config (config)
  "Validate CONFIG against the service's schema, for the service's configuration slot."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-tool-fs-config (config)
  "Validate CONFIG and answer the deployment plist the service registers under.

The original plugin's `CONFIG' channel ran the schema before `apply', so an
omitted switch took its declared default.  ACTIVATE calls this first, which is
what makes an unusable cap register nothing at all."
  (multiple-value-bind (value issues) (check-config (or config '()))
    (when issues
      (error 'cordis:validation-error :issues issues))
    value))

(defun %assert-positive-integer (name value)
  "Refuse VALUE unless it is a positive integer, naming the upstream field NAME."
  (unless (and (integerp value) (plusp value))
    (error 'invalid-tool-fs-config-error :name name)))

(defun register-tool-fs (ctx services config)
  "Register the full `read'/`write'/`edit' filesystem tool suite, plus
`read_image' while an attachment store is injected.

CTX is the registration context; SERVICES is the plist of the tool registry, the
prompt registry, the filesystem, the working-directory service, and the optional
attachment store, sandbox-policy resolver, approval service, and llm runtime the
composition supplies, so no tool body looks a service up.  Answers the disposers,
in registration order, that withdraw everything this call started.

Every read cap is asserted to be a positive integer before either registration,
because windowing arithmetic on a zero or fractional cap misbehaves silently."
  (dolist (key '(:tools :prompts :fs :working-directory))
    (unless (getf services key)
      (error "tool-fs: the ~a service was not supplied" key)))
  (let* ((config (resolve-tool-fs-config config))
         (limit (or (getf config :read-limit) +read-limit+))
         (max-line-length (or (getf config :read-max-line-length)
                              +read-max-line-length+))
         (max-bytes (or (getf config :read-max-bytes) +read-max-bytes+))
         (stream-min-size (or (getf config :read-stream-min-size) +stream-min-size+)))
    (%assert-positive-integer "readLimit" limit)
    (%assert-positive-integer "readMaxLineLength" max-line-length)
    (%assert-positive-integer "readMaxBytes" max-bytes)
    (%assert-positive-integer "readStreamMinSize" stream-min-size)
    ;; One escalation API shared by the three mutating tools.  It is built
    ;; before the first registration, so a confining filesystem without a policy
    ;; resolver refuses the whole mount instead of leaving the read tools behind;
    ;; it is built even when every mutating tool is off, because that is a
    ;; composition error rather than a registration detail.
    (let ((sandbox (make-fs-sandbox-controller
                    (getf services :fs)
                    (getf services :sandbox-policy)
                    (getf services :approval))))
      (append
       (when (getf config :read)
         (register-read-tool ctx services (list :limit limit
                                                :max-line-length max-line-length
                                                :max-bytes max-bytes
                                                :stream-min-size stream-min-size)))
       ;; read_image is composition-conditional: without an injected attachment
       ;; store the deployment cannot durably commit image bytes, so the tool never
       ;; registers.
       (when (and (getf config :read-image) (getf services :attachments))
         (list (register-read-image-tool ctx services)))
       (when (getf config :write) (register-write-tool ctx services sandbox))
       (when (getf config :edit) (register-edit-tool ctx services sandbox))
       (when (getf config :apply-patch)
         (register-apply-patch-tool ctx services sandbox))))))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-fs-inject+ (list +tool-runtime-service-name+
                                                 +fs-service-name+
                                                 +system-prompt-service-name+
                                                 +working-directory-service-name+)
  :test #'equalp
  :documentation "The services the original plugin declared, in its own order.

A list rather than a vector: the inject resolver reads a list as service names.
The native service takes the instances as constructor arguments; this constant is
the row's dependency spelling.  The attachment store, sandbox-policy resolver,
approval service, and llm runtime are optional instances the hosted rule also
passes, because the original resolved them per call and conditionally.")

(define-service tool-fs-service
    (:documentation
     "The model-facing `read', `read_image', `write', `edit', and `apply_patch'
filesystem tools, their prompt guidance, and their mutation controller.

CONTEXT is the registration context; SERVICES is the plist of the tool registry,
the prompt registry, the filesystem, the working-directory service, and the
optional attachment store, sandbox-policy resolver, approval service, and llm
runtime the tools read, so the composition wires the dependencies instead of the
tools looking them up.  ACTIVATE resolves the configuration, registers the enabled
tools and their guidance, and keeps every disposer; DEACTIVATE withdraws them in
reverse order.")
  ((context :initarg :context :reader tool-fs-service-context)
   (services :initarg :services :reader tool-fs-service-services)
   (configuration :initarg :configuration :initform nil
                  :reader tool-fs-service-configuration)
   (disposers :initform '() :accessor tool-fs-service-disposers)))

(defmethod activate ((service tool-fs-service))
  "Register the enabled filesystem tools and their prompt guidance.

The configuration is resolved first, so a deployment with an unusable cap
registers nothing at all."
  (setf (tool-fs-service-disposers service)
        (register-tool-fs (tool-fs-service-context service)
                          (tool-fs-service-services service)
                          (tool-fs-service-configuration service)))
  service)

(defmethod deactivate ((service tool-fs-service))
  (dolist (dispose (reverse (tool-fs-service-disposers service)))
    (funcall dispose))
  (setf (tool-fs-service-disposers service) '())
  (values))
