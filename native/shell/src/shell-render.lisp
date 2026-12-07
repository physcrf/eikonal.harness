;;;; render.lisp --- the exit-status marker parser
;;;;
;;;; Port of `packages/shell/shell/src/render.ts'.  The shell tools' renderers
;;;; append `[exit code: N]' or `[killed by signal: X]' markers, and this is their
;;;; inverse: it splits a rendered result into the output body and the structured
;;;; exit status.  Replay retains only the rendered content text, so a terminal
;;;; presentation must recover the exit pill here.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   The regular expressions are string scans
;;;;     `/\n\[killed by signal: ([^\]\n]+)\]$/' and `/\n\[exit code: (\d+)\]$/' are
;;;;     hand-written scans here, because CL-PPCRE is not a dependency of this
;;;;     package for two anchored patterns.  The scans require the same three
;;;;     things the patterns do: the marker's leading newline, its closing bracket
;;;;     at the very end of the text, and a payload with no bracket or newline in
;;;;     it — so ordinary output that merely ends in marker-like text is not
;;;;     matched.
;;;;   A result is a plist
;;;;     `ParsedExitStatus' is `{body} & ({exitCode} | {signal})'.  A plist carries
;;;;     the same shape, so PARSED-EXIT-STATUS reads the members and only the
;;;;     status that was recovered appears.  `exitCode: 0' is a present member, so
;;;;     a clean exit still names :EXIT-CODE 0.

(in-package #:eikonal.harness.native.shell)

(defun %trailing-marker (text open payload-p)
  "Answer (VALUES BODY PAYLOAD) when TEXT ends with a marker.

The marker is a newline, OPEN, a payload accepted by PAYLOAD-P, and a closing
bracket at the very end of TEXT.  The payload excludes brackets and newlines, which
is what the original's `[^\\]\\n]+' and `\\d+' both require.  Answers NIL when TEXT
does not end with such a marker."
  (let ((close (position #\] text :from-end t)))
    (when (and close (= close (1- (length text))))
      (let ((start (search open text :from-end t)))
        (when (and start
                   (> start 0)
                   (char= #\Newline (char text (1- start)))
                   (> close (+ start (length open))))
          (let ((payload (subseq text (+ start (length open)) close)))
            (when (and (not (find #\] payload))
                       (not (find #\Newline payload))
                       (funcall payload-p payload))
              (values (subseq text 0 (1- start)) payload))))))))

(defun %decimal-digits-p (text)
  "Whether TEXT is one or more decimal digits, the original's `\\d+'."
  (and (plusp (length text))
       (every (lambda (character) (digit-char-p character 10)) text)))

(defun parse-exit-status (text)
  "Split TEXT into its output body and the structured exit status it ends with.

The inverse of the `[exit code: N]' / `[killed by signal: X]' markers the shell
tools' renderers append.  A killed marker yields :SIGNAL; otherwise a non-zero
marker yields :EXIT-CODE; absent both means a clean exit 0.

The consumed marker is removed from :BODY because a terminal presentation shows the
exit status as its own pill.  Other markers (timeout, sandbox denial) stay in the
body, as upstream keeps them.  The signal marker outranks the exit marker.

Answers `(:BODY TEXT [:SIGNAL KEYWORD] [:EXIT-CODE N])' — for a signal kill
:EXIT-CODE is absent, and the clean case names :EXIT-CODE 0."
  (multiple-value-bind (body signal)
      (%trailing-marker text "[killed by signal: " (lambda (payload)
                                                     (declare (ignore payload))
                                                     t))
    (when body
      (return-from parse-exit-status (list :body body :signal signal))))
  (multiple-value-bind (body exit-code)
      (%trailing-marker text "[exit code: " #'%decimal-digits-p)
    (when body
      (return-from parse-exit-status
        (list :body body :exit-code (parse-integer exit-code)))))
  (list :body text :exit-code 0))

(defun parsed-exit-status-body (result)
  "RESULT's marker-free output body."
  (getf result :body))

(defun parsed-exit-status-exit-code (result)
  "RESULT's recovered exit code, or NIL when the marker named a signal instead."
  (getf result :exit-code))

(defun parsed-exit-status-signal (result)
  "RESULT's recovered terminating signal, or NIL when the marker named an exit code."
  (getf result :signal))
