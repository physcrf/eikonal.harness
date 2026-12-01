;;;; render.lisp --- model-facing result rendering for the bash tool
;;;;
;;;; Port of `shell/tool-bash/src/render.ts'.  One finished foreground run is
;;;; shaped into the text the model sees: stdout, then a marked stderr section,
;;;; then exit-status markers.  One background read is shaped into the
;;;; `job_output' delta the model sees, plus any loss or sandbox notice.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   `renderResult' takes the CANONICAL wire object, not a ShellRunResult
;;;;     Upstream `ShellRunResult' and the tool's canonical JSON output happen to
;;;;     carry the same camelCase keys, so `renderResult(result as …ShellRunResult)'
;;;;     is a cast.  The port's `ShellRunResult' is a keyword-keyed plist (see
;;;;     EIKONAL.HARNESS.SHELL.SHELL) while the canonical output is the WIRE object the declared
;;;;     output schema validates, so RENDER-RESULT reads `"exitCode"', `"stdout"',
;;;;     and the rest by their wire names — the shape the `render' callback receives.
;;;;   `renderProcessRead' takes the seam's own shapes
;;;;     `ShellProcessRead' and `ShellSandboxInfo' are keyword-keyed plists in the
;;;;     port, so the background renderer reads those directly.
;;;;   The regular expression is a code-point scan
;;;;     `raw.replace(/\n+$/, \'\')' strips every trailing newline; a Common Lisp
;;;;     scan counts them, because CL-PPCRE is not a dependency of this package for
;;;;     one anchored pattern.
;;;;   `parseExitStatus' is re-exported from the shell seam
;;;;     Its one home is EIKONAL.HARNESS.SHELL.SHELL, which owns the marker contract both bash
;;;;     and (unported) pwsh renderers emit; this file re-exports it so a consumer
;;;;     keeps one import root, exactly as upstream re-exports it.

(in-package #:eikonal.harness.native.tool-bash)

;;; ---------------------------------------------------------------------------
;;; Reading the canonical wire object
;;; ---------------------------------------------------------------------------

(defun %wire (object key)
  "KEY's value in the canonical wire OBJECT, or NIL when it is absent.

The output schema's field names are strings, so the reader is the port's
wire-object reader rather than GETF, which compares keys with EQL."
  (json-object-field object key))

(defun modes-names (modes)
  "MODES rendered as the wire strings a schema enum spells.

A mode is a keyword in the sandbox vocabulary and a string in the wire object, so
this is the one crossing between the two."
  (map 'vector (lambda (mode) (string-downcase (string mode))) modes))

;;; ---------------------------------------------------------------------------
;;; One foreground run
;;; ---------------------------------------------------------------------------

(defun %stream-text (output)
  "OUTPUT's canonical text, with the truncation notice and spill path appended
when it lost bytes.

OUTPUT is a wire object (`\"text\"', `\"truncated\"', `\"spillPath\"'), the shape the
declared output schema validates."
  (if (%wire output "truncated")
      (format nil "~a~%[output truncated; full output: ~a]"
              (%wire output "text")
              (or (%wire output "spillPath") "(unavailable)"))
      (%wire output "text")))

(defun %ends-with-newline-p (text)
  "Whether TEXT is non-empty and ends with a newline."
  (and (plusp (length text)) (char= (char text (1- (length text))) #\Newline)))

(defun render-result (result &optional (escalation-modes '()))
  "Shape one finished canonical run into the text the model sees.

RESULT is the tool's canonical foreground output — `\"exitCode\"', `\"signal\"',
`\"timedOut\"', `\"stdout\"', `\"stderr\"', and optionally `\"sandbox\"' — the same
object the declared output schema validates.

Non-zero exits are reported, not errored: only infrastructure failures surface as
`isError' results.  ESCALATION-MODES is the escalation targets this composition
advertises; a non-empty list adds the same-turn hint after a denial marker.

Answers the output body (or `(no output)'), then any sandbox/timeout/signal/exit
markers, each on its own line, with the exit marker last because PARSED-EXIT-STATUS
anchors there."
  (let* ((out (%stream-text (%wire result "stdout")))
         (err (%stream-text (%wire result "stderr")))
         (body out))
    (when (plusp (length err))
      ;; Single newline between sections (stdout usually ends with one already).
      (when (and (plusp (length body)) (not (%ends-with-newline-p body)))
        (setf body (concatenate 'string body (string #\Newline))))
      (setf body (concatenate 'string body "[stderr]" (string #\Newline) err)))
    (when (zerop (length body))
      (setf body "(no output)"))
    (let ((markers '()))
      (let ((sandbox (%wire result "sandbox")))
        (when (and sandbox (%wire sandbox "denied"))
          (push (sandbox-denial-marker (%wire sandbox "mode")) markers)
          (when escalation-modes
            (push (escalation-hint-marker "command") markers))))
      ;; A command may trap SIGTERM and exit 0 after timeout; still report it.
      (when (%wire result "timedOut")
        (push (format nil "[timed out after ~ams]" (%wire result "timeoutMs")) markers))
      (let ((signal (%wire result "signal")))
        (if (not (json-null-p signal))
            (push (format nil "[killed by signal: ~a]" signal) markers)
            (unless (eql (%wire result "exitCode") 0)
              (push (format nil "[exit code: ~a]" (%wire result "exitCode")) markers))))
      (setf markers (nreverse markers))
      (if (null markers)
          body
          (progn
            (unless (%ends-with-newline-p body)
              (setf body (concatenate 'string body (string #\Newline))))
            (format nil "~a~{~a~^~%~}" body markers))))))

;;; ---------------------------------------------------------------------------
;;; One background read
;;; ---------------------------------------------------------------------------

(defun render-process-read (read &optional sandbox (escalation-modes '()))
  "Shape one background-process READ into the `job_output' delta the model sees.

READ is a EIKONAL.HARNESS.SHELL.SHELL plist carrying `:DELTA' and `:LOSSY', plus the
full-stream spill paths when in-memory truncation dropped unread bytes.  SANDBOX,
when supplied, is the settled sandbox fact of a confined process.

Answers the delta with any loss or sandbox notice appended; empty-delta rendering
(`(no new output)') is the generic job controller's job, not this function's."
  (let ((notices '()))
    (when (shell-process-read-lossy read)
      (let ((paths (remove nil (list (shell-process-read-stdout-spill-path read)
                                     (shell-process-read-stderr-spill-path read)))))
        (push (format nil "[some output was dropped from memory; full output: ~a]"
                      (if paths (format nil "~{~a~^, ~}" paths) "(unavailable)"))
              notices)))
    (when sandbox
      (cond
        ((shell-sandbox-info-runner-failed sandbox)
         (push (format nil
                       "[sandbox: the sandbox runner itself failed under ~a mode — ~
                        the command did not run; this is a sandbox problem, not a command failure]"
                       (string-downcase (string (shell-sandbox-info-mode sandbox))))
               notices))
        ((shell-sandbox-info-denied sandbox)
         (push (sandbox-denial-marker (shell-sandbox-info-mode sandbox)) notices)
         (when escalation-modes
           (push (escalation-hint-marker "command") notices)))))
    (setf notices (nreverse notices))
    (let ((delta (shell-process-read-delta read)))
      (if (null notices)
          delta
          (format nil "~a~a~{~a~^~%~}"
                  delta
                  (if (and (plusp (length delta)) (not (%ends-with-newline-p delta)))
                      (string #\Newline)
                      "")
                  notices)))))
