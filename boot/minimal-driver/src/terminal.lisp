;;;; terminal.lisp --- the interactive entry: prompts in, a turn's transcript out
;;;;
;;;; The terminal counterpart of the socket in SERVER.LISP.  It exists because a
;;;; driver a person talks to should not have to open a port: it mounts the same
;;;; tree through BOOT-TREE, keeps one agent for the whole session so a follow-up
;;;; sees what came before, and prints each turn as the turn settles.
;;;;
;;;; Differently from the original:
;;;;
;;;;   Upstream's terminal surfaces are a client and a task runner
;;;;     `--profile tui' renders `packages/client/*' into a terminal, and
;;;;     `packages/bundle/headless' runs one task from the command line.  Neither
;;;;     comes apart in small pieces — the first is a UI framework, the second a
;;;;     runner with its own startup row and a session lease.  What is here is the
;;;;     smallest interactive form of the same tree, chosen rather than ported,
;;;;     like the JSON-RPC framing in SERVER.LISP.
;;;;
;;;;   The answer and the transcript share one stream
;;;;     `headless' keeps stdout for the answer and stderr for reasoning because a
;;;;     supervisor parses it, and it streams reasoning as it arrives.  Nothing
;;;;     parses this and a promise cannot be a stream here, so one stream carries
;;;;     the turn whole, with the reasoning and tool lines prefixed.
;;;;
;;;;   The turn is printed after it settles
;;;;     A reader gets the turn's rows in order but not as they happen; see
;;;;     DEPLOYMENT.LISP for why there is no listener to stream from.

(in-package #:eikonal.harness.boot.minimal-driver)

(defparameter +repl-prompt+ "dsh> "
  "What the interactive entry prints before it reads a line.")

(defparameter +repl-exit-command+ "/exit"
  "The line that ends an interactive session, besides end of input.")

(defparameter +repl-arguments-limit+ 300
  "How much of one tool call's arguments the transcript prints.")

(defparameter +repl-result-limit+ 2000
  "How much of one tool result the transcript prints.")

(defun %clip (text limit)
  "TEXT clipped to LIMIT characters, with a marker when something was dropped."
  (if (> (length text) limit)
      (format nil "~a[... ~d characters clipped]"
              (subseq text 0 limit) (- (length text) limit))
      text))

(defun %print-transcript (output session since)
  "Print the rows SESSION gained from message index SINCE to OUTPUT, oldest first."
  (dolist (row (turn-transcript session since))
    (case (getf row :kind)
      (:reasoning
       (format output "~&reasoning: ~a~%"
               (%clip (getf row :text) +repl-result-limit+)))
      (:tool-call
       (format output "~&tool ~a ~a~%"
               (getf row :name)
               (%clip (getf row :arguments) +repl-arguments-limit+)))
      (:tool-result
       (format output "~&  ~:[result~;result (error)~]: ~a~%"
               (getf row :is-error)
               (%clip (string-right-trim '(#\Newline) (getf row :text))
                      +repl-result-limit+)))
      (:text
       (format output "~&~a~%" (string-right-trim '(#\Newline) (getf row :text))))))
  nil)

(defun open-repl (options &key (input *standard-input*) (output *standard-output*))
  "Boot the tree OPTIONS names and answer the interactive driver, without a listener.

OPTIONS is the START options plist; its `:PORT' is resolved and then unused,
because this entry opens no port.

The answer is a plist carrying `:CTX', `:CONFIG', `:TREE-PATH', `:AGENT',
`:SESSION', `:INPUT', `:OUTPUT', and `:STOP', a function of no arguments that
disposes the deployment.  The agent is created once, here, so every prompt in the
session is a follow-up on one conversation."
  (let ((config (resolve-config options)))
    (multiple-value-bind (ctx path) (boot-tree config)
      (multiple-value-bind (agent id) (create-agent ctx config (getf config :workspace))
        (declare (ignore id))
        (let ((driver (list :ctx ctx
                            :config config
                            :tree-path path
                            :agent agent
                            :session (agent-session agent)
                            :input input
                            :output output)))
          (setf (getf driver :stop)
                (lambda () (dispose-tree (getf driver :ctx) (getf driver :tree-path))))
          driver)))))

(defun run-repl (driver)
  "Read prompts from DRIVER's input until end of input or the exit command.

Each line that is not blank is one turn: the agent is driven and the turn's
transcript is printed to DRIVER's output.  Answers `:EXIT' or `:EOF', which is why
the loop stopped."
  (let ((input (getf driver :input))
        (output (getf driver :output))
        (agent (getf driver :agent))
        (session (getf driver :session)))
    (loop
      (format output "~&~a" +repl-prompt+)
      (force-output output)
      (let ((line (read-line input nil :eof)))
        (when (eq line :eof)
          (format output "~&")
          (return :eof))
        (let ((prompt (string-trim '(#\Space #\Tab #\Return) line)))
          (cond
            ((zerop (length prompt)) nil)
            ((string= prompt +repl-exit-command+)
             (format output "~&")
             (return :exit))
            (t
             (let ((since (length (session-derive-messages session))))
               (run-turn agent prompt)
               (%print-transcript output session since)))))))))

(defun repl (options &key (input *standard-input*) (output *standard-output*) prepare)
  "Run the interactive entry over OPTIONS until its input ends or `/exit' is typed.

PREPARE, when stated, is called with the open driver before the first prompt; it
is the seam a test registers a scripted adapter through, and a deployment that
needs no preparation leaves it out.

Answers `:EXIT' or `:EOF', and disposes the deployment on either."
  (let ((driver (open-repl options :input input :output output)))
    (unwind-protect
         (progn
           (%print-banner driver)
           (when prepare (funcall prepare driver))
           (run-repl driver))
      (funcall (getf driver :stop)))))

(defun %print-banner (driver)
  "Print where DRIVER points and how to leave it, to DRIVER's output."
  (let* ((config (getf driver :config))
         (view (ensure-minimal-config config))
         (output (getf driver :output)))
    (format output "~&minimal driver, interactive: workspace ~a, model ~a/~a.~%~
                      ~&Type a prompt and press return; ~a or end of input leaves.~%"
            (minimal-config-workspace view)
            (minimal-config-provider view)
            (minimal-config-model view)
            +repl-exit-command+)
    (force-output output)))
