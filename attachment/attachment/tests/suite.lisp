;;;; suite.lisp --- the suite, its fixtures, its helpers, and its entry point

(in-package #:eikonal.harness.attachment.attachment/tests)

(def-suite attachment-suite
  :description "The durable attachment storage seam: request-image geometry, wire-form admission, and the store's contract.")

(in-suite attachment-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------
;;; FiveAM's own SIGNALS macro is not used: it expands to HANDLER-BIND, whose
;;; type specifier SBCL evaluates, so a case that writes a bare condition name
;;; there compiles a variable reference and fails as an unbound variable.

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun plist-key-present-p (plist key)
  "Whether PLIST states KEY as one of its own keys."
  (loop for tail on plist by #'cddr
        thereis (eq (car tail) key)))

;;; ---------------------------------------------------------------------------
;;; Shape helpers
;;; ---------------------------------------------------------------------------

(defun octets (&rest values)
  "A `(unsigned-byte 8)' vector holding VALUES, standing in for a `Uint8Array'."
  (coerce values '(vector (unsigned-byte 8))))

(defun repeat-string (unit count)
  "UNIT repeated COUNT times."
  (with-output-to-string (stream)
    (dotimes (index count)
      (write-string unit stream))))

(defun image (value &optional (media-type "image/png"))
  "One `SaveImageAttachment' with a single byte VALUE, as the original's helper."
  (list :data (octets value)
        :media-type media-type
        :name (format nil "~d.png" value)))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defparameter +limits+
  (list :max-image-bytes 4
        :max-images-per-message 2
        :max-message-image-bytes 5
        :max-image-pixels 4
        :max-image-dimension 2000
        :media-types (vector "image/png"))
  "The deployment limits the original's fixtures use, as ImageAttachmentLimits.")

(defparameter +file-ref+
  (list :attachment-id (concatenate 'string "sha256:" (repeat-string "ab" 32))
        :name "notes.txt"
        :bytes 1)
  "A durable file reference, matching the one the index spec's file cases use.")

(defparameter +admission-file-ref+
  (list :attachment-id "file-1" :name "notes.md" :bytes 12)
  "A durable file reference, matching the one the admission spec's fixtures use.")

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'attachment-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness attachment storage seam Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness attachment storage seam test suite failed."))
    passed))
