;;;; suite.lisp --- the suite, its fixtures, and the entry point
;;;;
;;;; The reporting style is the one eikonal.harness.native.storage-protocol and
;;;; eikonal.harness.native.storage-json use.  Two refusal readers live here
;;;; rather than one, because this form's own family descends from `error' while
;;;; the hub's family and a backend's are a different family: a case that expects
;;;; a pass-through backend refusal and one that expects a domain refusal must not
;;;; be satisfied by the other.
;;;;
;;;; The durable fixture is the native stack: the storage hub mounted under the
;;;; consumer-visible `storage' symbol, the native JSON backend over a scratch
;;;; root, and the native domain service mounted through the compat bridge with
;;;; `:provide nil', resolving its dependencies with HOST-SERVICE.  The service's
;;;; own provide capability publishes the facility under
;;;; +STORAGE-DOMAIN-SERVICE-NAME+, which is the key a consumer resolves it by.
;;;; Scattered written documents are removed after the suite, so a green run does
;;;; not leave scratch trees behind.

(in-package #:eikonal.harness.native.storage-domain/tests)

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(def-suite storage-domain-suite
  :description "The storage domain data form: declarations, opened domains, the change event, and the durability contract.")

(in-suite storage-domain-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it answered instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-storage-code (code thunk)
  "Call THUNK and answer whether it signalled a STORAGE-ERROR carrying CODE.

A domain refusal is a different family and answers NIL here, which is what makes
a case about a pass-through backend failure assert a pass-through."
  (handler-case (progn (funcall thunk) nil)
    (storage-error (condition) (eq code (storage-error-code condition)))
    (error () nil)))

(defun signalled-domain-code (code thunk)
  "Call THUNK and answer whether it signalled a DOMAIN-ERROR carrying CODE.

A hub or backend refusal answers NIL here, and so does a different domain code."
  (handler-case (progn (funcall thunk) nil)
    (domain-error (condition) (eq code (domain-error-code condition)))
    (error () nil)))

(defun plist-has-key-p (plist key)
  "Whether PLIST states KEY at all, whatever its value.

A descriptor states an optional member only when the spec declared it, and NIL is
the empty list as well as an absent one, so a case that asserts absence asks this."
  (loop for (candidate) on plist by #'cddr
        thereis (eq candidate key)))

;;; ---------------------------------------------------------------------------
;;; Recording `domain/changed'
;;; ---------------------------------------------------------------------------

(defstruct (change-recorder (:constructor make-change-recorder))
  "A growable log of change payloads, in the order they were emitted."
  (entries nil :type list))

(defun record-change (recorder change)
  "Append CHANGE to RECORDER, answering NIL so a listener returns nothing."
  (setf (change-recorder-entries recorder)
        (nconc (change-recorder-entries recorder) (list change)))
  nil)

(defun recorded-changes (recorder)
  "RECORDER's changes, oldest first, as a fresh list."
  (copy-list (change-recorder-entries recorder)))

;;; ---------------------------------------------------------------------------
;;; Conditions only the cases raise
;;; ---------------------------------------------------------------------------

(define-condition hostile-observer-error (error)
  ()
  (:documentation
   "Raised by a case's deliberately throwing `domain/changed' listener.

A listener that returns an error is the one way an observer could try to reject a
write that has already committed, so the case needs an error of its own to throw."
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "hostile observer" stream)))))

;;; ---------------------------------------------------------------------------
;;; Scratch roots
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '())
(defvar *counter* 0)

(defun strip-slashes (path)
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun %suffix ()
  (format nil "~6,'0x" (logand (+ (incf *counter*) (random #x1000000)) #xffffff)))

(defun make-scratch-dir (&optional (prefix "dsh-domain-"))
  "Create an owner-only scratch directory under the temporary directory."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (concatenate 'string base "/" prefix (%suffix))
        when (handler-case (progn (sb-posix:mkdir path #o700) t)
               (sb-posix:syscall-error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it, without following a symlink."
  (let ((mode (handler-case (sb-posix:stat-mode (sb-posix:lstat path))
                (sb-posix:syscall-error () nil))))
    (when mode
      (cond ((sb-posix:s-isdir mode)
             (let ((prefix (concatenate 'string (strip-slashes path) "/")))
               (dolist (sub (uiop:subdirectories prefix))
                 (remove-tree (strip-slashes (namestring sub))))
               (dolist (file (uiop:directory-files prefix))
                 (sb-posix:unlink (namestring file))))
             (sb-posix:rmdir path))
            (t (sb-posix:unlink path)))))
  (values))

(defun remove-scratch (path)
  "Remove the scratch tree PATH, answering T when it is gone."
  (handler-case
      (progn (remove-tree path)
             (handler-case (progn (sb-posix:lstat path) nil)
               (sb-posix:syscall-error () t)))
    (error (condition)
      (format *error-output* "~&scratch cleanup: cannot remove ~a: ~a~%" path condition)
      nil)))

(defun cleanup-scratch ()
  "Remove every scratch root this suite created, answering how many remain."
  (let ((failures 0))
    (dolist (root *scratch-dirs*)
      (unless (remove-scratch root)
        (incf failures)))
    (setf *scratch-dirs* '())
    failures))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests storage-domain-suite "Harness native storage domain Common Lisp port"
  :cleanup #'cleanup-scratch)
