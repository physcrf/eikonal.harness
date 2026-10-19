;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(def-suite session-format-v3-to-v4-suite
  :description "Declared message traversal, released V3 source conversion, and native V4 producer attribution.")

(in-suite session-format-v3-to-v4-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions and fixtures
;;; ---------------------------------------------------------------------------

(defun signalled-with (fragment thunk)
  "Whether THUNK signals a SESSION-FORMAT-ERROR whose report names FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (session-format-error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun same (a b)
  "Whether A and B hold the same structure, comparing general vectors element-wise.

EQUAL does not compare general vectors, so an expected `#()' would never match the
empty vector a value carries; EQUALP would, but it is case-insensitive on strings."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun refused-p (thunk)
  "Whether THUNK signals any error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun event (type data)
  "One logical event with the released row's three companion members."
  (list :type type :seq 0 :time 1 :data data))

(defun user-message (&optional (id "u"))
  "A user message object."
  (list :id id :role :user :source (list :kind :user) :content (vector)))

(defun changed-id (message)
  "MESSAGE with a different id, a fresh object."
  (let ((copy (copy-list message)))
    (setf (getf copy :id) "u2")
    copy))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'session-format-v3-to-v4-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness session-format v3-to-v4 Common Lisp port~%"
            passed)
    (unless passed
      (error "The session-format v3-to-v4 test suite failed."))
    passed))
