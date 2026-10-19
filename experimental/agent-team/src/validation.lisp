;;;; validation.lisp --- input normalization for Team commands
;;;;
;;;; Port of `packages/experimental/agent-team/src/validation.ts': the one required-text
;;;; rule and the workspace-relative write-scope rule every roster and task command
;;;; shares.
;;;;
;;;; Differences from the original:
;;;;   A refusal is a condition
;;;;     `TEAM-INVALID-ARGUMENT' and `TEAM-INVALID-WRITE-SCOPE' are the codes the original
;;;;     puts in its `TeamError'; the conditions carry them as their `:code'.

(in-package #:eikonal.harness.experimental.agent-team)

(define-condition team-invalid-argument (error)
  ((message-text :initarg :message-text :reader team-invalid-argument-message)
   (code :initarg :code :initform "TEAM_INVALID_ARGUMENT"
         :reader team-invalid-argument-code))
  (:report (lambda (condition stream)
             (write-string (team-invalid-argument-message condition) stream))))

(define-condition team-invalid-write-scope (error)
  ((value :initarg :value :reader team-invalid-write-scope-value)
   (code :initform "TEAM_INVALID_WRITE_SCOPE" :reader team-invalid-write-scope-code))
  (:report (lambda (condition stream)
             (format stream "invalid workspace-relative write scope ~s"
                     (team-invalid-write-scope-value condition)))))

(defun required-text (value field max-length)
  "VALUE trimmed and validated as one required human-authored string.

The empty string and a value over MAX-LENGTH are both refusals, because every command
that takes text means it: an empty objective or a name of a thousand characters is a
caller mistake, not a task."
  (let ((text (if (stringp value)
                  (string-trim '(#\Space #\Tab #\Newline #\Return) value)
                  "")))
    (when (zerop (length text))
      (error 'team-invalid-argument
             :message-text (format nil "~a must be non-empty" field)))
    (when (> (length text) max-length)
      (error 'team-invalid-argument
             :message-text (format nil "~a exceeds ~a characters" field max-length)))
    text))

(defun %windows-drive-p (text)
  (and (>= (length text) 2)
       (alpha-char-p (char text 0))
       (char= (char text 1) #\:)))

(defun write-scope (value)
  "VALUE normalized as a workspace-relative write-scope prefix.

Backslashes become slashes, one leading `./' is dropped, and trailing slashes are
trimmed.  What remains must be relative and free of empty, `.`, or `..` segments: a
scope is a prefix inside the workspace, never an escape from it."
  (let* ((slashes (substitute #\/ #\\ (if (stringp value) value "")))
         (after-dot (if (and (> (length slashes) 1)
                             (char= (char slashes 0) #\.)
                             (char= (char slashes 1) #\/))
                        (subseq slashes 2)
                        slashes))
         (normalized (string-right-trim "/" after-dot)))
    (when (or (zerop (length normalized))
              (char= (char normalized 0) #\/)
              (%windows-drive-p normalized))
      (error 'team-invalid-write-scope :value value))
    (let ((segments (uiop:split-string normalized :separator "/")))
      (when (some (lambda (segment)
                    (or (zerop (length segment))
                        (equal segment ".")
                        (equal segment "..")))
                  segments)
        (error 'team-invalid-write-scope :value value)))
    normalized))
