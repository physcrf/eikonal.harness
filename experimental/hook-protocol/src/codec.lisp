;;;; codec.lisp --- decoding a hook process outcome
;;;;
;;;; Port of `codec.ts': exit 0 may carry structured JSON or plain stdout; exit 2
;;;; blocks with stderr as the reason; every other exit is a non-blocking error.
;;;;
;;;; Differences from the original:
;;;;   The parse is total
;;;;     Malformed JSON on a clean exit leaves the plain stdout available and adds
;;;;     no structured fields, which is the reference engines' lenience.
;;;;   Keys are read as wire fields
;;;;     A JSON object is a string-keyed plist, so members are read with
;;;;     JSON-OBJECT-FIELD rather than GETF.

(in-package #:eikonal.harness.experimental.hook-protocol)

(defparameter +blocking-exit-code+ 2
  "The exit code a hook uses to signal a blocking error (stderr becomes the reason).")

(defun %trimmed (text)
  (string-trim '(#\Space #\Tab #\Newline #\Return) text))

(defun %string-field (object key)
  (let ((value (json-object-field object key)))
    (when (stringp value) value)))

(defun %boolean-field (object key)
  (let ((value (json-object-field object key)))
    (when (member value '(t nil) :test #'eq)
      (if (eq value t) t :false))))

(defun %object-field (object key)
  (let ((value (json-object-field object key)))
    (when (json-object-p value) value)))

(defun %top-level-decision (value)
  "The legacy top-level decision, which is only `approve' or `block'."
  (cond ((equal value "approve") :approve)
        ((equal value "block") :block)
        (t nil)))

(defun %permission-decision (value)
  "A `hookSpecificOutput.permissionDecision', which is `allow'/`deny'/`ask' only."
  (cond ((equal value "allow") :allow)
        ((equal value "deny") :deny)
        ((equal value "ask") :ask)
        (t nil)))

(defun %apply-structured (output parsed expected-event-name)
  "Fold PARSED's members into OUTPUT, honouring the event discriminator."
  (let ((continue (%boolean-field parsed "continue")))
    (when continue (setf (hook-output-continue output) continue)))
  (let ((stop-reason (%string-field parsed "stopReason")))
    (when stop-reason (setf (hook-output-stop-reason output) stop-reason)))
  (let ((system-message (%string-field parsed "systemMessage")))
    (when system-message (setf (hook-output-system-message output) system-message)))
  (let ((decision (%top-level-decision (%string-field parsed "decision"))))
    (when decision (setf (hook-output-decision output) decision)))
  (let ((reason (%string-field parsed "reason")))
    (when reason (setf (hook-output-reason output) reason)))
  (let ((hso (%object-field parsed "hookSpecificOutput")))
    (when hso
      (let ((event-name (%string-field hso "hookEventName")))
        ;; The discriminator is surfaced even on a mismatch, so the record shows
        ;; what a malformed block claimed.
        (when event-name (setf (hook-output-hook-event-name output) event-name))
        (unless (and expected-event-name
                     (not (equal event-name expected-event-name)))
          (let ((permission (%permission-decision (%string-field hso "permissionDecision"))))
            (when permission (setf (hook-output-decision output) permission)))
          (let ((reason (%string-field hso "permissionDecisionReason")))
            (when reason (setf (hook-output-reason output) reason)))
          (let ((context (%string-field hso "additionalContext")))
            (when context (setf (hook-output-additional-context output) context)))
          (let ((updated (%object-field hso "updatedInput")))
            (when updated (setf (hook-output-updated-input output) updated)))))))
  output)

(defun parse-hook-output (exit-code stdout stderr &optional expected-event-name)
  "Decode a hook process outcome into a HOOK-OUTPUT.

EXIT-CODE is the process exit or NIL when it could not be run; EXPECTED-EVENT-NAME,
when stated, guards the event-scoped `hookSpecificOutput' block."
  (let* ((trimmed-err (%trimmed stderr))
         (trimmed-out (%trimmed stdout))
         (output (make-hook-output :exit-code exit-code
                                   :stderr trimmed-err
                                   :stdout trimmed-out)))
    ;; Both dialects treat exit 2 as a block with stderr as its reason.
    (when (eql exit-code +blocking-exit-code+)
      (setf (hook-output-decision output) :block)
      (when (plusp (length trimmed-err))
        (setf (hook-output-reason output) trimmed-err)))
    ;; Structured stdout is valid only for a clean exit, and only when it looks
    ;; like a JSON object.
    (when (eql exit-code 0)
      (when (and (plusp (length trimmed-out))
                 (char= (char trimmed-out 0) #\{))
        (let ((parsed (handler-case (json-parse trimmed-out)
                        (error () nil))))
          (when (json-object-p parsed)
            (%apply-structured output parsed expected-event-name)))))
    output))
