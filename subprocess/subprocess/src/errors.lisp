;;;; errors.lisp --- the refusals the subprocess seam authors on its own behalf
;;;;
;;;; Port of the one typed failure in `packages/subprocess/subprocess/src' plus
;;;; the stand-in every unimplemented member needs.  Upstream declares
;;;; `SubprocessExecutableNotFoundError extends Error' in `index.ts' and throws
;;;; it from the local provider; the abstract members of `SubprocessRuntime' and
;;;; of the two handle interfaces are compile-time obligations there, so a
;;;; provider that does not implement one is a build failure rather than a
;;;; runtime refusal.  Nothing is abstract in a dynamically typed language, so the
;;;; members are generic functions whose method on the base class refuses, and
;;;; this file names that refusal.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   A class and a code, on a root of its own
;;;;     SUBPROCESS-ERROR-CODE is the programmatic tag on the pattern
;;;;     SETTINGS-ERROR-CODE set; no caller parses a report.  The base inherits
;;;;     the bare `error' rather than a Cordis class, because the original's
;;;;     `SubprocessExecutableNotFoundError' extends the platform's `Error' and
;;;;     not `HarnessError' — a lookup miss never travels the tool-result channel
;;;;     — and the base is named for the module, as every sibling module's base
;;;;     is.
;;;;
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value the caller needs keeps that value in a slot
;;;;     and computes the report from it, which is the reading
;;;;     EIKONAL.HARNESS.SANDBOX.SANDBOX settled on: one place a message can be wrong instead
;;;;     of two.
;;;;
;;;;   The program is quoted, not JSON-quoted
;;;;     Both lookup sentences interpolate `JSON.stringify(command)' upstream,
;;;;     which escapes a backslash, a quote, and every control character.  The
;;;;     port writes the program between plain double quotes instead, the
;;;;     spelling EIKONAL.HARNESS.SANDBOX.SANDBOX:MAKE-SANDBOX-UNAVAILABLE-ERROR uses, so a
;;;;     program name holding one of those characters renders differently.  A
;;;;     program name is a path or a bare name, so the two agree on everything
;;;;     that reaches this refusal in practice.
;;;;
;;;;   The provider prefix is part of the sentence
;;;;     Both sentences begin with `subprocess-local:', the only provider that
;;;;     throws the class.  A second provider would write its own prefix, and
;;;;     would need a slot for it; the port keeps the original's text as it
;;;;     stands until such a provider exists.

(in-package #:eikonal.harness.subprocess.subprocess)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition subprocess-error (error)
  ((code :initarg :code :reader subprocess-error-code))
  (:documentation
   "Base for every refusal the subprocess capability seam authors itself.

CODE is the stable machine-readable tag — `:unimplemented-operation',
`:executable-not-found' — and is what a caller routes on.  Every subclass reports
the wording the original threw or, for the two refusals the original had no class
for, the wording this port gave them.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (subprocess-error-code condition)))))

(defun %unimplemented (object operation)
  "Report that OBJECT implements nothing for OPERATION.

Lives here rather than beside the members that signal it — VOCABULARY — because
this is the first component loaded, so both the handle members and the service
methods can reach it.  EIKONAL.HARNESS.SANDBOX.SANDBOX:%%UNIMPLEMENTED sits in its index
instead, its members all being on the one service class."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of object))
         :operation operation))

(define-condition unimplemented-operation-error (subprocess-error)
  ((object-class :initarg :object-class
                 :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation
              :reader unimplemented-operation-error-operation))
  (:default-initargs :code :unimplemented-operation)
  (:documentation
   "An abstract member was called on a provider or handle that implements nothing
for it.

OBJECT-CLASS is the class the call reached and OPERATION is the member's name,
each interpolated exactly as the port interpolated it.  A backend states that it
implements the member by writing a method on it; the method on the base class is
what a backend that does not falls back to.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))

;;; ---------------------------------------------------------------------------
;;; The executable-lookup failure
;;; ---------------------------------------------------------------------------

(define-condition subprocess-executable-not-found-error (subprocess-error)
  ((command :initarg :command
            :reader subprocess-executable-not-found-error-command)
   (absolute :initarg :absolute :initform nil
             :reader subprocess-executable-not-found-error-absolute-p))
  (:default-initargs :code :executable-not-found)
  (:documentation
   "SUBPROCESS-RESOLVE-EXECUTABLE completed without finding an executable file.

COMMAND is the program the caller asked for and ABSOLUTE is whether it was given
as a path rather than as a bare PATH name, which is what selects the sentence: a
path is verified, a bare name is searched, and the two misses mean different
things to a caller reading the log.")
  (:report (lambda (condition stream)
             (format stream "subprocess-local: command \"~a\" ~a"
                     (subprocess-executable-not-found-error-command condition)
                     (if (subprocess-executable-not-found-error-absolute-p condition)
                         "is not an executable file"
                         "was not found on PATH")))))

;;; ---------------------------------------------------------------------------
;;; The inherited control channel
;;; ---------------------------------------------------------------------------

(define-condition inherited-control-channel-error (subprocess-error)
  ()
  (:default-initargs :code :control-channel-not-inherited)
  (:documentation
   "OPEN-INHERITED-CONTROL-CHANNEL was called without the launch marker that
authorizes it.

The original throws a bare `Error' here.  The marker is absent or wrong, so the
descriptor the launch was supposed to inherit is not this channel's to trust; the
failure of an unopenable descriptor is left to the platform, which signals it with
its own condition, exactly as `Socket({ fd })' does there.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "subprocess control channel was not inherited"))))
