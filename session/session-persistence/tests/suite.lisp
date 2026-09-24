;;;; suite.lisp --- the suite, its helpers, and its entry point

(in-package #:dsh.session.session-persistence/tests)

(def-suite session-persistence-suite
  :description "The backend-shared storage contract and the stable error vocabulary.")

(in-suite session-persistence-suite)

;;; ---------------------------------------------------------------------------
;;; Assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so a batch or an event list
would never match a literal one; EQUALP would, but it is case-insensitive on
strings, which would let a session id of the wrong case pass.  This compares
vectors element-wise and conses pairwise, in order, and falls back to EQUAL."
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

(defun signals-p (thunk)
  "Call THUNK and answer whether it signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT.

The original matches its failures by message, because the ones that are not a
typed error carry no class to match; the same report is what this port can match."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none.

The original catches the thrown value so a case can compare its identity and read
its fields; a condition is what is caught here, and both are the same."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

;;; ---------------------------------------------------------------------------
;;; Stored metadata
;;; ---------------------------------------------------------------------------

(defun meta (id &optional cwd)
  "A minimal stored header for ID, as the original's shared `meta' helper.

Its `cwd' is stated only when given, which is what the original's spread does: an
absent key and a stated one are two different headers, and the storage contract
reads keys by presence."
  (append (list :version +session-format-version+
                :id id
                :created-at 1000
                :is-seeded :false)
          (when cwd (list :cwd cwd))))

(defun meta-with-version (id version)
  "META for ID with its version replaced, for the version-gate cases."
  (list* :version version (cddr (meta id))))

(defparameter +location+ (list :kind "jsonl" :path "/store/session.jsonl")
  "The artifact location a backend with one file per session reports.

Held in one variable because the cases compare it by identity: the original's
refusal carries the very object the backend passed, and so does this one.")

(defun user-message (seq)
  "A stored user/message event with a well-formed identified message."
  (list :type :user/message
        :seq seq
        :time (1+ seq)
        :data (list :id "stored-user"
                    :role :user
                    :content (vector (list :type :text :text "hi"))
                    :source (list :kind :user))
        :surface-op :append))

(defun turn-event (type seq &optional data)
  "One turn event of TYPE at SEQ carrying DATA."
  (list :type type :seq seq :time (1+ seq) :data (or data (list :turn 1))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'session-persistence-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness session persistence Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness session persistence test suite failed."))
    passed))
