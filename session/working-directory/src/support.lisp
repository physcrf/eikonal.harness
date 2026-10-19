;;;; support.lisp --- the two small helpers the service shares
;;;;
;;;; JSON-QUOTE stands in for `JSON.stringify' on the one value the service embeds
;;;; in prose, a directory path; CURRENT-DIRECTORY stands in for `process.cwd()'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Only a string is quoted
;;;;     `JSON.stringify(path)' is a string encoder here, not a general serializer:
;;;;     the service quotes paths and nothing else, so a single-purpose helper with
;;;;     the same escaping is smaller than routing every notice through the JSON
;;;;     library.  Control characters use the `\u00XX' form the original emits.
;;;;   A directory spelling comes from UIOP, and keeps no trailing slash
;;;;     `process.cwd()' answers an absolute path without a trailing slash; UIOP's
;;;;     answer keeps one, so it is stripped except at the root.

(in-package #:eikonal.harness.session.working-directory)

(defun %json-quote (text)
  "TEXT as a JSON string literal, quotes included.

Escapes the quote, the backslash, and every character below U+0020, using the
short forms for newline, tab, carriage return, and backspace and `\\u00XX' for the
rest, which is what `JSON.stringify' emits for a path."
  (with-output-to-string (out)
    (write-char #\" out)
    (loop for character across text
          do (case character
               (#\" (write-string "\\\"" out))
               (#\\ (write-string "\\\\" out))
               (#\Newline (write-string "\\n" out))
               (#\Tab (write-string "\\t" out))
               (#\Return (write-string "\\r" out))
               (#\Backspace (write-string "\\b" out))
               (#\Page (write-string "\\f" out))
               (t (if (< (char-code character) #x20)
                      (format out "\\u~4,'0x" (char-code character))
                      (write-char character out)))))
    (write-char #\" out)))

(defun %strip-trailing-slashes (path)
  "PATH without trailing slashes, except that the root keeps its one slash."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun %current-directory ()
  "The process working directory, absolute and without a trailing slash."
  (%strip-trailing-slashes (namestring (uiop:getcwd))))

(defun %check-aborted (signal)
  "Signal WORKING-DIRECTORY-ABORTED-ERROR when SIGNAL has already fired."
  (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
    (error 'working-directory-aborted-error
           :reason (eikonal.harness.util.timeout:abort-signal-reason signal)))
  (values))

(defun %assert-agent-active (agent)
  "Refuse an Agent whose fiber has already left the active state.

The original calls `agent.ctx.fiber.assertActive()' before every commit; that is
the same check, reached through the agent's own context."
  (cordis:fiber-assert-active (cordis:context-fiber (agent-ctx agent)))
  (values))
