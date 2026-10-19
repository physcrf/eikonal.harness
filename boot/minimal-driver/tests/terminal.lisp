;;;; terminal.lisp --- the interactive entry: prompts in, a transcript out
;;;;
;;;; The cases drive REPL over a scripted input stream, so no terminal and no pty
;;;; are needed for the ones that only answer text.  What is under test is the
;;;; loop — one agent for the whole session, a blank line is not a turn, `/exit'
;;;; and end of input both leave, and no port is opened — and the transcript, in
;;;; which a tool call and its result appear in order.  The tool case needs a real
;;;; shell and is guarded on `/dev/ptmx' like the socket suite's cases are.

(in-package #:eikonal.harness.boot.minimal-driver/tests)

(in-suite minimal-driver-suite)

(defun call-with-script (options lines prepare)
  "Run REPL over OPTIONS with LINES as its input, and answer reason and output.

OPTIONS is the driver's own options plist, LINES a list of lines to feed, and
PREPARE the function called with the open driver before the first prompt."
  (with-input-from-string (input (format nil "~{~a~%~}" lines))
    (let ((output (make-string-output-stream)))
      (values (repl options :input input :output output :prepare prepare)
              (get-output-stream-string output)))))

(defun mock-options (workspace)
  "REPL options pointing the driver at a scripted adapter."
  (list :workspace workspace
        :config-overrides (list :provider "mock" :model "mock")))

(defun register-adapter (adapter)
  "A PREPARE function registering ADAPTER on the driver's context."
  (lambda (driver)
    (llm-register-adapter (getf driver :ctx) (list "mock") adapter)))

(defun request-text (request)
  "The concatenated text of every message REQUEST carries.

A provider-neutral request holds message objects rather than wire JSON, so the
question `did the follow-up carry the first exchange?' is answered through the
same readers the answer is."
  (with-output-to-string (out)
    (loop for message across (getf request :messages)
          do (loop for block across (message-content message)
                   when (eq (content-block-type block) :text)
                     do (write-string (content-block-text block) out)))))

;;; ---------------------------------------------------------------------------
;;; The loop
;;; ---------------------------------------------------------------------------

(test answers-each-prompt-and-leaves-on-the-exit-command
  (let* ((workspace (make-scratch-dir))
         (adapter (make-instance 'mock-adapter
                                 :script (list (text-response "first answer")
                                               (text-response "second answer"))))
         (opened nil))
    (unwind-protect
         (multiple-value-bind (reason output)
             (call-with-script (mock-options workspace)
                               ;; A blank line, then a second prompt, then the exit
                               ;; command, then a line that must not be read.
                               (list "one" "" "two" "/exit" "three")
                               (lambda (driver)
                                 (setf opened driver)
                                 (funcall (register-adapter adapter) driver)))
           (is (eq :exit reason))
           (is (search "minimal driver, interactive" output))
           (is (search "first answer" output))
           (is (search "second answer" output))
           ;; The blank line ran no turn, and the line after `/exit' never ran.
           (is (= 2 (length (served-requests adapter))))
           ;; One agent for the session: the second request carries the first
           ;; answer rather than starting over.
           (is (search "first answer"
                       (request-text (second (served-requests adapter)))))
           ;; This entry opens no listener, which is why it can run beside one.
           (is (null (getf opened :server))))
      (remove-scratch workspace))))

(test leaves-on-end-of-input
  (let* ((workspace (make-scratch-dir))
         (adapter (make-instance 'mock-adapter
                                 :script (list (text-response "the only answer")))))
    (unwind-protect
         (multiple-value-bind (reason output)
             (call-with-script (mock-options workspace) (list "hi")
                               (register-adapter adapter))
           (is (eq :eof reason))
           (is (search "the only answer" output))
           (is (= 1 (length (served-requests adapter)))))
      (remove-scratch workspace))))

(test main-serves-the-interactive-entry-when-asked
  ;; The flag is what a host states, so the dispatch itself is worth pinning: no
  ;; prompt is fed, which is enough to prove that `--stdio' reaches the terminal
  ;; entry and that entry binds no port.
  (let ((workspace (make-scratch-dir))
        (output (make-string-output-stream)))
    (let ((*standard-input* (make-string-input-stream ""))
          (*standard-output* output))
      (is (eq :eof (main (list "--stdio" "--workspace" workspace)))))
    (let ((text (get-output-stream-string output)))
      (is (search "minimal driver, interactive" text))
      (is (not (search "listening on port" text))))
    (remove-scratch workspace)))

;;; ---------------------------------------------------------------------------
;;; The transcript
;;; ---------------------------------------------------------------------------

(test shows-a-tool-call-then-its-result-then-the-answer
  ;; A host without /dev/ptmx cannot spawn the persistent shell, so there is no
  ;; tool to call; see SUITE.LISP's PTY-AVAILABLE-P.
  (if (not (pty-available-p))
      (skip "this host cannot open /dev/ptmx, so the bash tool cannot run")
      (let* ((workspace (make-scratch-dir))
             (adapter (make-instance
                       'mock-adapter
                       :script (list (tool-call-response "call-1" "bash"
                                                         (list "command"
                                                               "echo dsh-terminal-ok"))
                                     (text-response "all done")))))
        (unwind-protect
             (multiple-value-bind (reason output)
                 (call-with-script (mock-options workspace)
                                   (list "run it" "/exit")
                                   (register-adapter adapter))
               (is (eq :exit reason))
               (is (search "tool bash" output))
               (is (search "echo dsh-terminal-ok" output))
               ;; The result, not the call: the status trailer is written by the
               ;; tool after the shell reported, so finding it proves the result
               ;; row was read back out of the session.
               (is (search "[Command finished with exit code 0]" output))
               (is (search "all done" output)))
          (remove-scratch workspace)))))
