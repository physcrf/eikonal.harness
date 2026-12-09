;;;; index.lisp --- the driver's entry points: START, STOP, and MAIN
;;;;
;;;; One call mounts the two faces and hands the caller the three things a host
;;;; needs: the native host context, the tree file, and a function that tears both
;;;; down.
;;;; The upstream bundle has no counterpart for this layer — a
;;;; `cordis.patch.yml' composes a tree but does not own a process — so the shape
;;;; is chosen rather than ported, as the minimal driver's is.
;;;;
;;;; MAIN is the executable entry the goal asks for: it mounts the standard tree,
;;;; applies the startup audit, prints one line per row that did not activate, and
;;;; stops.  It opens no socket and reads no terminal because this driver's
;;;; deliverable is the composition itself: the model-facing surfaces a
;;;; deployment then drives are the minimal driver's, and this driver's job is to
;;;; prove that the standard profile's own rows mount.

(in-package #:eikonal.harness.boot.standard-driver)

(defun parse-options (argv)
  "ARGV as the driver's own option plist.

Accepts `--workspace DIR', `--home DIR', `--permission-mode MODE', `--provider
NAME', `--model NAME', `--api-key-env NAME', and `--base-url URL'.  Anything else
is refused rather than ignored, so a typo cannot silently mount a differently
configured tree."
  (loop with options = '()
        with rest = argv
        while rest
        for flag = (pop rest)
        do (cond
             ((member flag '("--workspace" "--home" "--permission-mode" "--provider"
                             "--model" "--api-key-env" "--base-url")
                      :test #'string=)
              (let ((value (pop rest)))
                (when (or (null value) (zerop (length value)))
                  (error "standard-driver: ~a needs a value" flag))
                (setf (getf options
                            (intern (string-upcase (subseq flag 2)) :keyword))
                      value)))
             (t (error "standard-driver: unknown option ~s" flag)))
        finally (return options)))

(defun default-recovery-policy ()
  "The turn recovery policy this deployment defaults to.

Dev/debug (`DSH_DEBUG' truthy or `*DEBUG-POLICY*' enabled) gets
`:INTERACTIVE', so a failed tool call's restarts show up at the debugger; a
production boot gets `:FAIL-FAST', which declines every signal and is behaviourally
identical to not installing a policy at all.  Callers pass the instance as
RUN-TURN's `:recovery-policy'."
  (if (eikonal.harness.util.debug-policy:debug-policy-enabled-p)
      (make-instance 'eikonal.harness.native.tools:interactive-policy)
      (make-instance 'eikonal.harness.native.tools:fail-fast-policy)))

(defun start (&optional options)
  "Mount the standard tree over OPTIONS and answer the driver.

The answer is a plist carrying `:CTX' (the native host context), `:CONFIG' (the resolved
configuration), `:TREE-PATH' (NIL since RH3.1: the tree is mounted from the
in-memory manifest, not a generated file), `:INACTIVE' (every row that did not
activate), and `:STOP', a function of no arguments that disposes the context.
A tree that fails to mount signals before a driver exists."
  ;; The dev image's `:debug` policy is wired before the first mount so a boot
  ;; failure itself reaches the debugger; a production boot (`DSH_DEBUG` unset)
  ;; installs the same hook but it delegates to the previous one.
  (install-debug-policy)
  (let* ((config (resolve-config options)))
    (multiple-value-bind (ctx path) (boot-tree config)
      (let ((driver (list :ctx ctx :config config :tree-path path
                          :inactive (audit-tree ctx))))
        (setf (getf driver :stop) (lambda () (stop driver)))
        driver))))

(defun stop (driver)
  "Dispose DRIVER's deployment and answer T.

Accepts what START answered.  Disposal is idempotent, and a failure in either
step cannot strand the other."
  (dispose-tree (getf driver :ctx) (getf driver :tree-path)))

(defun %inactive-text (failure)
  "One line for FAILURE, the entry and the reason it is not active."
  (let* ((entry (eikonal.harness.native.host:inactive-entry-entry failure))
         (outcome (eikonal.harness.native.host:inactive-entry-outcome failure)))
    (format nil "~a (~a): ~a"
            (eikonal.harness.native.host:entry-id entry)
            (eikonal.harness.native.host:entry-name entry)
            (if (eq (eikonal.harness.native.host:startup-outcome-kind outcome) :failed)
                (format nil "failed: ~a"
                        (eikonal.harness.native.host:startup-outcome-error outcome))
                (format nil "pending on ~a"
                        (eikonal.harness.native.host:startup-outcome-missing outcome))))))

(defun report (driver &optional (stream *standard-output*))
  "Write DRIVER's mount summary and one line per row that did not activate.

Answers (VALUES ROWS INACTIVE), the declared row count and the number of inactive
rows, so a caller gates on the same numbers it prints.  This is the one report
MAIN and an image entry both use; an image deployment must not describe the tree
differently from the driver's own entry."
  (let ((inactive (getf driver :inactive))
        (rows (tree-row-count (getf driver :config))))
    (format stream "~&standard driver: ~d rows declared, ~d inactive~%"
            rows (length inactive))
    (dolist (failure inactive)
      (format stream "~&  ~a~%" (%inactive-text failure)))
    (force-output stream)
    (values rows (length inactive))))

(defun main (&optional (argv (rest sb-ext:*posix-argv*)))
  "Mount the standard tree named by ARGV, report the audit, and stop.

Answers T when every row activated and NIL otherwise, so a caller can gate on it;
the process's exit status is the caller's to set, which is what the minimal
driver's MAIN does too."
  (let* ((options (parse-options argv))
         (driver (start options))
         (inactive (getf driver :inactive)))
    (unwind-protect
         (progn
           (report driver)
           (null inactive))
      (funcall (getf driver :stop)))))
