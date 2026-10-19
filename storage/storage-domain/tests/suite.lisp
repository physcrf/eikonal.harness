;;;; suite.lisp --- the suite, its assertion helpers, and the entry point
;;;;
;;;; The reporting style is the one eikonal.harness.storage.storage and
;;;; eikonal.harness.storage.storage-json use.  Two refusal readers live here rather than
;;;; one, because this form's own family descends from `error' while the hub's
;;;; family and a backend's are a different family: a case that expects a
;;;; pass-through backend refusal and one that expects a domain refusal must not
;;;; be satisfied by the other.

(in-package #:eikonal.harness.storage.storage-domain/tests)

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
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'storage-domain-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness storage domain Common Lisp port~%" passed)
    (unless passed
      (error "The harness storage domain test suite failed."))
    passed))