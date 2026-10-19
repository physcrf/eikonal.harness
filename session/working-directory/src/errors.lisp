;;;; errors.lisp --- the refusals the working-directory service authors itself
;;;;
;;;; Upstream (`packages/session/working-directory/src/index.ts') throws bare
;;;; `Error's for every refusal.  The classes here are port-added structure, so a
;;;; caller can route on a code instead of parsing a sentence; each report keeps
;;;; the original's wording, including the JSON-quoted path.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   The abort reason is a value, not a rethrown exception
;;;;     `signal.throwIfAborted()' rethrows the exact reason a controller passed.
;;;;     Here the reason rides WORKING-DIRECTORY-ABORTED-ERROR's slot, which is
;;;;     what a caller compares instead of an exception identity.
;;;;   An empty requested path is its own class
;;;;     The original reuses a bare Error whose message names `cd must not be
;;;;     empty'; a distinct class makes that refusal recognizable without reading
;;;;     the report.

(in-package #:eikonal.harness.session.working-directory)

(define-condition working-directory-error (error)
  ((code :initarg :code :reader working-directory-error-code))
  (:documentation
   "Base for every refusal this service authors.

CODE is the stable machine-readable tag, and every subclass reports the sentence
the original threw.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (working-directory-error-code condition)))))

(define-condition working-directory-empty-path-error (working-directory-error)
  ()
  (:default-initargs :code :working-directory-empty-path)
  (:documentation
   "SET was asked for the empty string, which names no directory.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "working-directory: cd must not be empty" stream))))

(define-condition working-directory-not-found-error (working-directory-error)
  ((path :initarg :path :reader working-directory-not-found-error-path))
  (:default-initargs :code :working-directory-not-found)
  (:documentation
   "A requested or restored path is missing, or names something that is not a
directory.  PATH is the spelling the caller used, uncanonicalized.")
  (:report (lambda (condition stream)
             (format stream "working-directory: directory does not exist: ~a"
                     (%json-quote (working-directory-not-found-error-path condition))))))

(define-condition working-directory-not-absolute-error (working-directory-error)
  ((path :initarg :path :reader working-directory-not-absolute-error-path))
  (:default-initargs :code :working-directory-not-absolute)
  (:documentation
   "The configured DEFAULT-DIRECTORY is not absolute, which is the one
configuration mistake the original rejects when the service is constructed.")
  (:report (lambda (condition stream)
             (format stream "working-directory: defaultDirectory must be absolute, got ~s"
                     (working-directory-not-absolute-error-path condition)))))

(define-condition working-directory-aborted-error (working-directory-error)
  ((reason :initarg :reason :initform nil :reader working-directory-aborted-error-reason))
  (:default-initargs :code :working-directory-aborted)
  (:documentation
   "The caller's signal fired before the change committed.  REASON is whatever the
controller aborted with, the value `signal.throwIfAborted()' would rethrow.")
  (:report (lambda (condition stream)
             (format stream "working-directory: change aborted~@[ (~a)~]"
                     (working-directory-aborted-error-reason condition)))))

(define-condition working-directory-agent-required-error (working-directory-error)
  ()
  (:default-initargs :code :working-directory-agent-required)
  (:documentation
   "A model-facing call arrived without an Agent, which the tool refuses because
the directory is a Session fact.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "working_directory requires an agent Session" stream))))
