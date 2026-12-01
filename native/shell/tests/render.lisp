;;;; render.lisp --- the exit-status parse contract
;;;;
;;;; The inverse of the `[exit code: N]' / `[killed by signal: X]' markers
;;;; `dsh-tool-bash' appends.  This pins the parse's own edges (marker-like output,
;;;; body slicing) once, at the seam that owns it.

(in-package #:eikonal.harness.native.shell/tests)

(in-suite shell-suite)

(defun nl (fragments)
  "FRAGMENTS joined with a newline between each, the way an output body reads."
  (format nil "~{~a~^~%~}" fragments))

(test recovers-a-clean-exit-0-with-the-body-verbatim-when-no-marker-is-present
  (is (equal (list :body (nl '("hi" "" "")) :exit-code 0)
             (parse-exit-status (nl '("hi" "" "")))))
  (is (equal (list :body "" :exit-code 0) (parse-exit-status ""))))

(test recovers-a-non-zero-exit-and-strips-only-its-marker-from-the-body
  (is (equal (list :body "oops" :exit-code 3)
             (parse-exit-status (nl '("oops" "[exit code: 3]")))))
  ;; The marker needs the leading newline and the end of the string, so a clean
  ;; result whose output merely ENDS in marker-like text is not read as a failure
  ;; and the text stays in the body.
  (is (equal (list :body "[exit code: 5]" :exit-code 0)
             (parse-exit-status "[exit code: 5]"))))

(test recovers-a-signal-kill-ahead-of-any-non-zero-exit-marker
  (is (equal (list :body "gone" :signal "SIGKILL")
             (parse-exit-status (nl '("gone" "[killed by signal: SIGKILL]")))))
  ;; A fake signal marker with no leading newline is output, not a kill.
  (is (equal (list :body "[killed by signal: SIGKILL]" :exit-code 0)
             (parse-exit-status "[killed by signal: SIGKILL]"))))

(test keeps-markers-no-pill-shows-timeout-in-the-body
  (is (equal (list :body (nl '("slow" "[timed out after 100ms]")) :exit-code 143)
             (parse-exit-status (nl '("slow" "[timed out after 100ms]"
                                     "[exit code: 143]"))))))
