;;;; index.lisp --- the filesystem tool suite plugin
;;;;
;;;; Port of `fs/tool-fs/src/index.ts'.  Model-facing read, read_image, write, and
;;;; edit tools over `ctx.fs'.  This package owns schemas, validation, read
;;;; windows, formatting, and observation events, never a concrete provider.  An
;;;; optional event policy supplies mutation guards; without one the tools use
;;;; unconditional provider calls.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The config schema is SCHEMA-OBJECT, and the plugin is one DEFPLUGIN
;;;;     `export const name', `inject', `Config', and `apply' are one Cordis
;;;;     plugin whose name symbol's hyphenated form is the id a configuration row
;;;;     writes.  Every cap declares the default the original declares.
;;;;   `apply' is REGISTER-TOOL-FS
;;;;     `apply' is CL:APPLY, which the package lock forbids rebinding, so the
;;;;     entry point is REGISTER-TOOL-FS; the plugin calls the same function.
;;;;   `read_image' keeps its composition-conditional registration
;;;;     `ctx.inject(['attachments'], …)' is CORDIS:CONTEXT-INJECT, so the tool
;;;;     exists only while a durable attachment store is mounted.  Its execute
;;;;     body keeps the defensive re-check for a direct caller.
;;;;   The positive-integer check refuses a float spelling
;;;;     `Number.isInteger(1.0)' is true in JavaScript; this port's check is
;;;;     INTEGERP, so a JSON number spelled `30000.0' would be refused.  No decimal
;;;;     spelling of a read cap appears in a deployment config.

(in-package #:dsh.fs.tool-fs)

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
                                     +stream-min-size+)))
  "The plugin's configuration shape.

Every cap declares the default the original declares, so an omitted key resolves
to the same value and an explicit one stands — including a stated zero, which the
positive-integer assertion then refuses.")

(defun check-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

(defun %assert-positive-integer (name value)
  "Refuse VALUE unless it is a positive integer, naming the upstream field NAME."
  (unless (and (integerp value) (plusp value))
    (error 'invalid-tool-fs-config-error :name name)))

(defun register-tool-fs (ctx config)
  "Register the full `read'/`write'/`edit' filesystem tool suite, plus
`read_image' while an attachment store is mounted.

Every read cap is asserted to be a positive integer before either registration,
because windowing arithmetic on a zero or fractional cap misbehaves silently."
  (let ((limit (or (getf config :read-limit) +read-limit+))
        (max-line-length (or (getf config :read-max-line-length)
                             +read-max-line-length+))
        (max-bytes (or (getf config :read-max-bytes) +read-max-bytes+))
        (stream-min-size (or (getf config :read-stream-min-size) +stream-min-size+)))
    (%assert-positive-integer "readLimit" limit)
    (%assert-positive-integer "readMaxLineLength" max-line-length)
    (%assert-positive-integer "readMaxBytes" max-bytes)
    (%assert-positive-integer "readStreamMinSize" stream-min-size)
    (register-read-tool ctx (list :limit limit
                                  :max-line-length max-line-length
                                  :max-bytes max-bytes
                                  :stream-min-size stream-min-size))
    ;; read_image is composition-conditional: without a mounted attachment store
    ;; the deployment cannot durably commit image bytes, so the tool never
    ;; registers.
    (cordis:context-inject
     ctx (list +attachments-service-name+)
     (lambda (image-ctx image-config)
       (declare (ignore image-config))
       (register-read-image-tool image-ctx)))
    ;; One escalation API shared by both mutating tools.
    (let ((sandbox (make-fs-sandbox-controller ctx)))
      (register-write-tool ctx sandbox)
      (register-edit-tool ctx sandbox))
    nil))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(cordis:defplugin tool-fs
    (:inject (list +tool-runtime-service-name+
                   +fs-service-name+
                   +system-prompt-service-name+)
     :config #'check-config)
    (ctx config)
  "Load the filesystem tool suite plugin: register `read', `write', and `edit',
and `read_image' while an attachment store is mounted."
  (register-tool-fs ctx config))