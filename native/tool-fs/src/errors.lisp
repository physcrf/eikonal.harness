;;;; errors.lisp --- the refusals the filesystem tool suite authors itself
;;;;
;;;; Port of the `throw new Error(…)' sites in `fs/tool-fs/src'.  Upstream writes
;;;; every one of them as a bare `Error'; the typed failures the tools raise
;;;; through `FsError' stay that seam's (`MAKE-FS-ERROR' and its code set), and
;;;; the guarded-mutation diagnostics keep reusing it, so only the untagged
;;;; refusals are classes here.  One family reaches the model as a tool error (a
;;;; malformed argument or an unreadable image) and the rest fail the service load
;;;; or an escalating call before anything executes.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal family, on a root of its own
;;;;     Every refusal here is a bare `Error' upstream, so the classes are new
;;;;     information rather than a ported shape.  TOOL-FS-ERROR-CODE is the
;;;;     programmatic tag and no caller parses a report.
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value the caller needs keeps that value in a slot
;;;;     and computes the report from it: one place a message can be wrong.
;;;;   The argument refusals share one class parameterized by their message
;;;;     `parseReadArgs', `parseWriteArgs', and `parseEditArgs' each throw a bare
;;;;     sentence; one class carrying the message keeps them one family, since no
;;;;     caller routes on which validator refused.
;;;;   The image refusals share one class parameterized by their message
;;;;     `read-image.ts' throws seventeen bare sentences, several built by
;;;;     interpolating the resolved path and the image limits; a message slot is
;;;;     what lets each keep its exact upstream wording without seventeen classes.

(in-package #:eikonal.harness.native.tool-fs)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition tool-fs-error (error)
  ((code :initarg :code :reader tool-fs-error-code))
  (:documentation
   "Base for every refusal the filesystem tool suite authors itself.

CODE is the stable machine-readable tag; the tool-result channel reports the
class name through the shared error vocabulary.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (tool-fs-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Configuration and composition
;;; ---------------------------------------------------------------------------

(define-condition invalid-tool-fs-config-error (tool-fs-error)
  ((name :initarg :name :reader invalid-tool-fs-config-error-name))
  (:default-initargs :code :invalid-tool-fs-config)
  (:documentation
   "A read cap in the service configuration is not a positive integer.

Upstream's `assertPositiveInteger' throws this at load, because windowing
arithmetic on a zero or fractional cap misbehaves silently.")
  (:report (lambda (condition stream)
             (format stream "tool-fs: ~a must be a positive integer"
                     (invalid-tool-fs-config-error-name condition)))))

(define-condition sandbox-policy-missing-composition-error (tool-fs-error)
  ()
  (:default-initargs :code :sandbox-policy-missing-composition)
  (:documentation
   "A confining filesystem is mounted but no shared sandbox-policy resolver is, so
the mutating tools cannot resolve the per-call policy the backend advertises.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "tool-fs: the mounted filesystem confines but ctx.sandboxPolicy is missing"))))

(define-condition sandbox-escalation-unavailable-error (tool-fs-error)
  ()
  (:default-initargs :code :sandbox-escalation-unavailable)
  (:documentation
   "An escalation argument reached a composition with no confining filesystem to
escalate, which the schema leaves reachable for a direct caller.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "sandbox_permissions is not available in this composition (no sandboxing filesystem to escalate)"))))

;;; ---------------------------------------------------------------------------
;;; The model-facing argument and image refusals
;;; ---------------------------------------------------------------------------

(define-condition invalid-tool-fs-argument-error (tool-fs-error)
  ((message :initarg :message :reader invalid-tool-fs-argument-error-message))
  (:default-initargs :code :invalid-tool-fs-argument)
  (:documentation
   "A tool argument that fails a value constraint the parameter schema cannot
express, with the exact sentence the original throws.")
  (:report (lambda (condition stream)
             (write-string (invalid-tool-fs-argument-error-message condition) stream))))

(define-condition invalid-image-read-error (tool-fs-error)
  ((message :initarg :message :reader invalid-image-read-error-message))
  (:default-initargs :code :invalid-image-read)
  (:documentation
   "A `read_image' refusal: an unsupported extension, an undecodable image, a
media type the deployment rejects, or a route that cannot inspect an image.")
  (:report (lambda (condition stream)
             (write-string (invalid-image-read-error-message condition) stream))))

(defun refusal (control &rest arguments)
  "Signal an INVALID-TOOL-FS-ARGUMENT-ERROR whose report is CONTROL applied."
  (error 'invalid-tool-fs-argument-error
         :message (apply #'format nil control arguments)))

(defun image-refusal (control &rest arguments)
  "Signal an INVALID-IMAGE-READ-ERROR whose report is CONTROL applied."
  (error 'invalid-image-read-error
         :message (apply #'format nil control arguments)))
