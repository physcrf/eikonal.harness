;;;; host-process.lisp --- `$.process.run' over the subprocess seam
;;;;
;;;; Port of the `process.run' op of `createHostOps' in
;;;; `packages/experimental/claude-code-mods/src/host-ops.ts'.  A mod runs one
;;;; argv, with no shell involved; both outputs are collected up to the seam's
;;;; byte ceiling, and the wait is bounded by the request's own timeout fused with
;;;; the caller's cancellation.
;;;;
;;;; Differences from the original:
;;;;   The subprocess runtime is an argument
;;;;     `ctx.get('subprocess')' is resolved once by the caller; here it is
;;;;     HOST-PROCESS-OPS's required argument.
;;;;   The deadline is a DEADLINE from EIKONAL.HARNESS.UTIL.TIMEOUT
;;;;     `AbortSignal.any([signal, AbortSignal.timeout(ms)])' becomes
;;;;     MAKE-DEADLINE, whose fused signal the spawn spec carries.  The timeout
;;;;     then reports through TIMEOUT-OF, which is how this port tells "the
;;;;     deadline expired" from "the caller cancelled".
;;;;   Output is read from the collectors after the exit
;;;;     The original holds a `collected' reader per stream; the port's reader is
;;;;     read once from offset zero after the process settled, which is the whole
;;;;     of what a foreground run wants.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defun %process-env (env)
  "ENV, a JSON object of name to string, as the seam's alist.

A member stated null removes the variable, which is what the seam's NIL value
means."
  (loop for (name value) on (or env '()) by #'cddr
        collect (cons (string name) value)))

(defun %process-output (collected)
  "The text COLLECTED's reader captured, or the empty string."
  (if collected
      (or (getf (subprocess-output-reader-read-from collected 0) :text) "")
      ""))

(defun host-process-ops (spawner current-directory
                         &key (process-timeout-ms 30000))
  "The `process.run' handler over SPAWNER, as a function of the op name.

SPAWNER is a function of one spawn spec answering a live handle — usually
`(lambda (spec) (subprocess-spawn runtime spec))'.  CURRENT-DIRECTORY is a function
of the calling agent answering its working directory, or NIL; PROCESS-TIMEOUT-MS is
the fallback wait."
  (lambda (op)
    (when (equal op "process.run")
      (lambda (input context)
        (let* ((argv (json-object-field input "argv"))
               (init (or (json-object-field input "init") '()))
               (timeout (or (json-object-field init "timeoutMs") process-timeout-ms))
               (cwd (or (json-object-field init "cwd")
                        (let ((agent (getf (getf context :binding) :agent)))
                          (if agent
                              (funcall current-directory agent)
                              (uiop:getcwd)))))
               (env (json-object-field init "env")))
          (unless (and (vectorp argv) (plusp (length argv))
                       (every #'stringp (coerce argv 'list)))
            (error "$.process.run needs a non-empty argv list of strings"))
          (let* ((deadline (make-deadline (getf context :signal) timeout "PROCESS_TIMEOUT"))
                 (signal (deadline-signal deadline)))
            (unwind-protect
                 (let* ((spec (append (list :argv (coerce argv 'vector)
                                            :cwd (if (pathnamep cwd) (namestring cwd) cwd)
                                            :stdio (list :stdin :ignore
                                                         :stdout (list :max-bytes +process-output-max-bytes+)
                                                         :stderr (list :max-bytes +process-output-max-bytes+))
                                            :grace-ms 1000
                                            :signal signal)
                                      (when env (list :env (%process-env env)))))
                        (handle (funcall spawner spec))
                        (outcome (subprocess-handle-done handle))
                        (collected (subprocess-handle-collected handle)))
                   (when (timeout-of signal "PROCESS_TIMEOUT")
                     (error "$.process.run: ~a did not exit within ~a ms"
                            (aref argv 0) timeout))
                   (let ((exit-code (getf outcome :exit-code)))
                     (unless exit-code
                       (error "$.process.run: ~a was terminated by signal ~a"
                              (aref argv 0) (getf outcome :signal)))
                     (list "exitCode" exit-code
                           "stdout" (%process-output (subprocess-collected-stdout collected))
                           "stderr" (%process-output (subprocess-collected-stderr collected)))))
              (deadline-dispose deadline))))))))
