;;;; errors.lisp --- the refusals the hub authors and the codes its backends use
;;;;
;;;; Port of packages/storage/storage/src/error.ts.
;;;;
;;;; The original declares ONE class carrying seven discriminant codes, because a
;;;; TypeScript consumer switches on `error.code'.  A Common Lisp caller routes on
;;;; the condition's type, which the framework already compares for it, so each
;;;; code is also a class here on one base that keeps the code readable.  The
;;;; original's own tag is still there: STORAGE-ERROR-CODE answers
;;;; `:backend-not-found' for a caller that wants the discriminant rather than
;;;; the class.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A code's class carries the fields its report needs
;;;;     The original interpolates a message at the throw site, so the name and
;;;;     the registered list are arguments to a format control.  A condition whose
;;;;     report is computed from slots cannot disagree with itself, so they are
;;;;     slots and the report is derived, which is the reading
;;;;     EIKONAL.HARNESS.SPILL.SPILL and EIKONAL.HARNESS.SESSION.SESSION-PERSISTENCE record for theirs.
;;;;   `cause' is a slot on the base
;;;;     `ErrorOptions.cause' is optional chaining onto the platform's error
;;;;     class.  A condition has no cause of its own, so the base carries one;
;;;;     MALFORMED-MEDIUM-ERROR is what a backend uses to hand on the failure it
;;;;     caught while parsing a medium.
;;;;   The three backend-facing codes state the fields the contract names
;;;;     `version-mismatch', `malformed-medium', and `closed' are thrown by
;;;;     backends, and `backend.lisp' is the contract text that says what each one
;;;;     means.  VERSION-MISMATCH-ERROR carries the unit name and both versions
;;;;     rather than a pre-rendered sentence, and MALFORMED-MEDIUM-ERROR carries
;;;;     the unit name and the cause.  The prose each reports is this port's: the
;;;;     original leaves it to the backend, so there is no wording to port.

(in-package #:eikonal.harness.native.storage-protocol)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition storage-error (eikonal.harness.storage.storage:storage-error)
  ((code :initarg :code :reader storage-error-code)
   (cause :initarg :cause :initform nil :reader storage-error-cause))
  (:documentation
   "Base for every refusal the storage hub and its backends author.

CODE is the original's stable discriminant — `:backend-not-found',
`:form-not-mounted', `:duplicate-backend', `:duplicate-mount',
`:version-mismatch', `:malformed-medium', `:closed' — and is what a caller that
routes on the tag rather than on the class reads.  CAUSE is the failure a backend
caught and hands on, or NIL.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (storage-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The hub's own refusals
;;; ---------------------------------------------------------------------------

(define-condition duplicate-backend-error (storage-error eikonal.harness.storage.storage:duplicate-backend-error)
  ((name :initarg :name :reader duplicate-backend-error-name))
  (:default-initargs :code :duplicate-backend)
  (:documentation
   "A backend is already registered under NAME, so the second registration is
refused rather than replacing the first.  NAME is the registry name, a string
chosen by the deployment.")
  (:report (lambda (condition stream)
             (format stream "storage backend '~a' is already registered"
                     (duplicate-backend-error-name condition)))))

(define-condition backend-not-found-error (storage-error eikonal.harness.storage.storage:backend-not-found-error)
  ((name :initarg :name :reader backend-not-found-error-name)
   (registered :initarg :registered :initform nil
               :reader backend-not-found-error-registered))
  (:default-initargs :code :backend-not-found)
  (:documentation
   "No backend is registered under NAME.  REGISTERED is the list of names that
are, so a diagnostic names what the deployment did configure instead of only what
it asked for.")
  (:report (lambda (condition stream)
             (format stream "storage backend '~a' is not registered (registered: ~a)"
                     (backend-not-found-error-name condition)
                     (let ((names (backend-not-found-error-registered condition)))
                       (if names (format nil "~{~a~^, ~}" names) "none"))))))

(define-condition duplicate-mount-error (storage-error eikonal.harness.storage.storage:duplicate-mount-error)
  ((name :initarg :name :reader duplicate-mount-error-name))
  (:default-initargs :code :duplicate-mount)
  (:documentation
   "A data form is already mounted under NAME.  NAME is a form key of the hub's
closed vocabulary — `:domain' — so the report spells it the way the original's
`String(form)' spelled it, in lower case.")
  (:report (lambda (condition stream)
             (format stream "storage form '~(~a~)' is already mounted"
                     (duplicate-mount-error-name condition)))))

(define-condition form-not-mounted-error (storage-error eikonal.harness.storage.storage:form-not-mounted-error)
  ((name :initarg :name :reader form-not-mounted-error-name))
  (:default-initargs :code :form-not-mounted)
  (:documentation
   "No data form is mounted under NAME.  Resolving an absent form is a refusal
rather than a NIL: a consumer reading a form its deployment did not mount is a
misconfiguration, which is what the original's `form()' throws for.")
  (:report (lambda (condition stream)
             (format stream "storage form '~(~a~)' is not mounted"
                     (form-not-mounted-error-name condition)))))

;;; ---------------------------------------------------------------------------
;;; The codes backends throw
;;; ---------------------------------------------------------------------------

(define-condition version-mismatch-error (storage-error eikonal.harness.storage.storage:version-mismatch-error)
  ((name :initarg :name :reader version-mismatch-error-name)
   (expected-version :initarg :expected-version
                     :reader version-mismatch-error-expected-version)
   (stored-version :initarg :stored-version
                   :reader version-mismatch-error-stored-version))
  (:default-initargs :code :version-mismatch)
  (:documentation
   "A unit's medium is stamped with a version other than the descriptor's.

NAME is the unit name, EXPECTED-VERSION the descriptor's, and STORED-VERSION the
one the medium carries.  A backend signals this from KV-OPEN-UNIT; see
`backend.lisp' for when it is reachable.")
  (:report (lambda (condition stream)
             (format stream "storage unit '~a' is stamped version ~a on the medium, \
not ~a"
                     (version-mismatch-error-name condition)
                     (version-mismatch-error-stored-version condition)
                     (version-mismatch-error-expected-version condition)))))

(define-condition malformed-medium-error (storage-error eikonal.harness.storage.storage:malformed-medium-error)
  ((name :initarg :name :reader malformed-medium-error-name))
  (:default-initargs :code :malformed-medium)
  (:documentation
   "A unit's medium cannot be read as that unit.  NAME is the unit name and the
base's STORAGE-ERROR-CAUSE holds the failure the parser raised, when it raised
one.")
  (:report (lambda (condition stream)
             (let ((cause (storage-error-cause condition)))
               (format stream "storage unit '~a' has a malformed medium"
                       (malformed-medium-error-name condition))
               (when cause
                 (format stream ": ~a" cause))))))

(define-condition closed-error (storage-error eikonal.harness.storage.storage:closed-error)
  ()
  (:default-initargs :code :closed)
  (:documentation
   "A unit was used after it was closed.

The contract is that any call after UNIT-CLOSE refuses, and the unit is what
knows it, so this condition names no unit of its own.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "the storage unit is closed" stream))))
