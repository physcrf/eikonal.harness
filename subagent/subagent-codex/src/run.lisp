;;;; run.lisp --- one Codex child's lifecycle
;;;;
;;;; Port of `subagent-codex/src/run.ts'.
;;;;
;;;; One-shot Codex child: spawn the app-server through the subprocess seam,
;;;; publish only after initialization and ephemeral thread creation, flatten
;;;; post-publication failures, and dispose to whole-range quiescence.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The app-server command is configuration, not a package path
;;;;     Upstream runs `process.execPath' plus the `@openai/codex' package-local
;;;;     wrapper, which is a fact of the npm package graph this port does not
;;;;     have.  A deployment states the command (default `codex') and its
;;;;     arguments (default `app-server --stdio'), and the command is resolved
;;;;     through the subprocess seam's own PATH search at start.
;;;;   No event loop, so no setImmediate ticks
;;;;     The original yields one turn between phases so frames and stderr already
;;;;     queued by an exiting child reach the host before a result settles.  This
;;;;     port's reads are synchronous, so a failed read has already been applied
;;;;     when the failure is classified.
;;;;   The child's stderr is inherited, not forwarded
;;;;     `child.stderr.on('data', chunk => writeFileSync(process.stderr.fd, chunk))'
;;;;     is `:stderr :inherit' in the spawn spec, which reaches the host's own
;;;;     stderr without a forwarding listener or its detach dance.
;;;;   The process watcher fails the wire
;;;;     `processFailure' is a rejecting promise the turn races; here a watcher
;;;;     thread blocks on the child's `done' and fails the wire, which wakes the
;;;;     turn with the same product facts.
;;;;   A teardown failure carries a single condition
;;;;     The original aggregates the run failure and the cleanup failure into an
;;;;     `AggregateError'; this port has no aggregate condition of its own, so the
;;;;     cleanup text is appended to the failure's message.
;;;;   The connection is injectable
;;;;     SPEC carries an optional `:CONNECT' — a function of the child's streams
;;;;     answering a wire peer — which is the same override the ACP port takes.
;;;;     Omitted, the run builds the production peer over the child's streams.

(in-package #:eikonal.harness.subagent.subagent-codex)

(defparameter +default-dispose-grace-ms+ 3000
  "Default POSIX grace between subprocess termination tiers.")

(defconstant +max-timer-delay-ms+ 2147483647
  "The largest delay a host timer takes, which is what a grace must fit.")

(define-condition codex-run-failure (error)
  ((facts :initarg :facts :reader codex-run-failure-facts)
   (message :initarg :message :reader codex-run-failure-message)
   (cause :initarg :cause :initform nil :reader codex-run-failure-cause))
  (:documentation
   "A Codex child failure whose message contains only fixed safe facts.")
  (:report (lambda (condition stream)
             (write-string (codex-run-failure-message condition) stream))))

(defun failure-diagnostic (facts)
  "The fixed safe failure line FACTS spell."
  (let ((fields (list "product: Codex"
                      (format nil "stage: ~a" (codex-failure-facts-stage facts))
                      (format nil "category: ~a" (codex-failure-facts-category facts)))))
    (when (codex-failure-facts-http-status facts)
      (setf fields (append fields
                           (list (format nil "HTTP status: ~a"
                                         (codex-failure-facts-http-status facts))))))
    (let ((outcome (codex-failure-facts-outcome facts)))
      (when (and outcome (getf outcome :exit-code))
        (setf fields (append fields (list (format nil "exit code: ~a"
                                                  (getf outcome :exit-code))))))
      (when (and outcome (getf outcome :signal))
        (setf fields (append fields (list (format nil "signal: ~(~a~)"
                                                  (getf outcome :signal)))))))
    (format nil "Product subagent failure (~{~a~^; ~})" fields)))

(defun %run-failure (facts &optional cause)
  "One Codex run failure carrying FACTS and the diagnostic they spell."
  (make-condition 'codex-run-failure
                  :facts facts
                  :message (format nil "subagent-codex: ~a" (failure-diagnostic facts))
                  :cause cause))

(defun codex-startup-failure (cause)
  "Hide an unpublished host failure behind fixed safe startup facts."
  (%run-failure (make-codex-failure-facts :stage "initialize" :category "unknown") cause))

;;; ---------------------------------------------------------------------------
;;; The task and the command
;;; ---------------------------------------------------------------------------

(defun text-task (prompt)
  "Validate and preserve the one-shot task before crossing the process boundary.

Answers the exact non-empty text blocks, in order."
  (when (zerop (length prompt))
    (error "subagent-codex: the one-shot task must contain only text blocks"))
  (let ((texts '()))
    (loop for block across prompt
          do (unless (eq :text (content-block-type block))
               (error "subagent-codex: the one-shot task must contain only text blocks"))
             (push (content-block-text block) texts))
    (setf texts (nreverse texts))
    (unless (some (lambda (text)
                    (plusp (length (string-trim '(#\Space #\Tab #\Newline #\Return #\Page)
                                                text))))
                  texts)
      (error "subagent-codex: the one-shot task must not be empty"))
    texts))

(defun codex-app-server-argv (spec)
  "The command line for one app-server child.

SPEC carries `:COMMAND' and `:ARGS'; the command is resolved through the
subprocess seam's PATH search, which is where upstream's package-local wrapper
path used to come from."
  (append (list (getf spec :command)) (getf spec :args)))

;;; ---------------------------------------------------------------------------
;;; Disposal
;;; ---------------------------------------------------------------------------

(defun dispose-codex-child (wire child)
  "Close the private wire, terminate the managed range, and wait for quiescence."
  (codex-wire-close wire)
  (handler-case
      (let ((stdin (subprocess-handle-stdin child)))
        (when stdin (close stdin)))
    (error () nil))
  (subprocess-handle-terminate child)
  (handler-case (subprocess-handle-wait-for-exit child)
    (error (condition)
      ;; The port's handle offers no non-blocking outcome peek, so the teardown
      ;; failure names the stage without the process facts the original had
      ;; already observed.
      (error (%run-failure (make-codex-failure-facts :stage "teardown"
                                                     :category "unknown")
                           condition))))
  ;; The child's streams ended with it, so now the reader can be joined: a reader
  ;; that outlived its descriptor would otherwise consume a later run's frames.
  (codex-wire-join wire)
  (handler-case (subprocess-handle-done child)
    (error () nil))
  nil)

;;; ---------------------------------------------------------------------------
;;; The run
;;; ---------------------------------------------------------------------------

(defun start-codex-run (request spec)
  "Start the app-server child and publish its one-shot run.

REQUEST is the resolved shared subagent request; SPEC carries the workspace, the
command, the environment overlay, the process service, and the diagnostic policy.
Answers the published run after initialization and ephemeral thread creation."
  (let* ((texts (text-task (getf request :prompt)))
         (signal (getf request :signal))
         (permission-mode (getf spec :permission-mode))
         (model (getf spec :model)))
    (when (and signal (abort-signal-aborted-p signal))
      (error "subagent-codex: request was aborted before app-server startup"))
    (let* ((command (funcall (getf spec :resolve-executable)
                             (getf spec :command) (getf spec :env)))
           (spawn-spec (list :argv (coerce (append (list command) (getf spec :args)) 'vector)
                             :cwd (getf spec :cwd)
                             ;; The child's stderr reaches the host's own stderr
                             ;; directly, and its stdin/stdout are the frames.
                             :stdio (list :stdin :pipe :stdout :pipe :stderr :inherit)
                             :grace-ms (getf spec :dispose-grace-ms)
                             :env (getf spec :env)))
           (child (handler-case (funcall (getf spec :spawn) spawn-spec)
                    (error (condition)
                      (error (codex-startup-failure condition))))))
      (let ((wire (make-codex-app-server-wire-over-peer
                   (funcall (or (getf spec :connect) #'make-codex-wire-peer)
                            (subprocess-handle-stdout child)
                            (subprocess-handle-stdin child))
                   permission-mode model)))
        ;; Publication is unconditional after this point: every failure is
        ;; either raised before the run exists, or flattened into its result.
        (let ((process-facts nil)
              ;; The diagnostic is shared between the turn thread that records it
              ;; and the run handle that reports it, which is the same one shared
              ;; variable the original's `collectDiagnostic' closure reads.
              (diagnostic nil)
              (run-abort (make-abort-signal))
              (attempt (make-job-completion)))
          (flet ((request-cancel ()
                   (unless (abort-signal-aborted-p run-abort)
                     (abort-signal-abort run-abort "subagent-codex: run cancelled locally")
                     (codex-wire-interrupt wire)))
                 (dispose-process ()
                   (dispose-codex-child wire child)))
            (let ((on-abort (and signal
                                 (abort-signal-listen
                                  signal
                                  (lambda (reason)
                                    (declare (ignore reason))
                                    (request-cancel))))))
              ;; A watcher observes the child's exit: an app-server that ends
              ;; before the terminal notification fails the wire, which is what
              ;; its stdout ending means.
              (eikonal.harness.threads:make-thread
               (lambda ()
                 (handler-case
                     (let ((outcome (subprocess-handle-done child)))
                       (setf process-facts (make-codex-failure-facts
                                            :stage "process" :category "process"
                                            :outcome outcome))
                       (%fail wire (%run-failure process-facts)))
                   (error (condition)
                     (setf process-facts (make-codex-failure-facts
                                          :stage "process" :category "unknown"))
                     (%fail wire (%run-failure process-facts condition)))))
               :name "codex process watcher")
              (handler-case
                  (progn
                    (codex-wire-start wire)
                    (codex-wire-initialize wire signal)
                    (codex-wire-start-thread wire (getf spec :cwd) signal))
                (error (condition)
                  (when on-abort (funcall on-abort))
                  (let ((failure (%run-failure
                                  (make-codex-failure-facts
                                   :stage "initialize" :category "unknown"
                                   :outcome (and process-facts
                                                 (codex-failure-facts-outcome
                                                  process-facts)))
                                  condition)))
                    (handler-case (dispose-process)
                      (error (cleanup)
                        (error (%run-failure
                                (codex-run-failure-facts failure)
                                (format nil "~a; ~a" failure cleanup)))))
                    (when (abort-signal-aborted-p run-abort)
                      (error "subagent-codex: request was aborted before run publication"))
                    (error failure))))
              ;; The turn runs on its own thread so publication answers first.
              (eikonal.harness.threads:make-thread
               (lambda ()
                 (progn
                   (flet ((record-failure-diagnostic (facts)
                            (let ((permission (codex-wire-collect-diagnostic wire)))
                              (setf diagnostic
                                    (if permission
                                        (format nil "~a~%~a" (failure-diagnostic facts)
                                                permission)
                                        (failure-diagnostic facts))))))
                     (handler-case
                         (let ((terminal (codex-wire-run-turn wire texts run-abort)))
                           (if (eq :completed (getf terminal :stop-reason))
                               (job-completion-settle attempt terminal)
                               (progn
                                 (record-failure-diagnostic
                                  (let ((facts (codex-wire-collect-failure wire)))
                                    (if process-facts
                                        (make-codex-failure-facts
                                         :stage (codex-failure-facts-stage facts)
                                         :category (codex-failure-facts-category facts)
                                         :http-status (codex-failure-facts-http-status facts)
                                         :outcome (codex-failure-facts-outcome process-facts))
                                        facts)))
                                 (job-completion-settle
                                  attempt (append terminal (list :diagnostic diagnostic))))))
                       (error (condition)
                         (record-failure-diagnostic
                          (if (typep condition 'codex-run-failure)
                              (codex-run-failure-facts condition)
                              (codex-wire-collect-failure wire)))
                         (job-completion-fail
                          attempt
                          (if (typep condition 'codex-run-failure)
                              condition
                              (%run-failure (codex-wire-collect-failure wire)
                                            condition))))))))
               :name "codex run turn")
              (subprocess-run-handle
               (list :id (subagent-run-id (random-uuid))
                     :result (settle-run-result
                              (list :attempt attempt
                                    :collect-output (lambda () (codex-wire-collect-output wire))
                                    :collect-diagnostic (lambda () diagnostic)
                                    :cancelled (lambda ()
                                                 (abort-signal-aborted-p run-abort))
                                    :on-error (getf spec :on-error)
                                    :on-abort (or on-abort (lambda () nil))))
                     :on-abort (or on-abort (lambda () nil))
                     :request-cancel #'request-cancel
                     :teardown #'dispose-process)))))))))
