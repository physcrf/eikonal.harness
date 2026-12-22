;;;; entry.lisp --- what the saved image does at startup
;;;;
;;;; ENTRY-POINT is the image's toplevel.  It parses the command line, applies
;;;; the deployment's debug policy, boots the standard driver's tree, reports the
;;;; same audit MAIN reports, and either exits or holds the process for a dev
;;;; attach.  It never calls ASDF: the systems were compiled when the image was
;;;; built, and startup is the driver's already-loaded functions.
;;;;
;;;; The debug policy is a seam, not an implementation (P4 owns the condition
;;;; policy).  INSTALL-DEBUG-POLICY calls *DEBUG-POLICY-INSTALLER* when a system
;;;; has registered one and supplies a documented fallback otherwise: a
;;;; production image prints the failure and exits non-zero, a debug image leaves
;;;; SBCL's interactive debugger in place and optionally starts Slynk.

(in-package #:eikonal.harness.boot.delivery)

(defparameter +version+ "1.0.0"
  "The delivery surface's version, printed by --version.")

(defvar *image-kind* :prod
  "Which image this process was saved from: `:PROD' or `:DEV'.

BUILD-IMAGE binds this before saving, so the value is part of the image rather
than an environment read at startup.  A development image defaults to the debug
policy and holds after a successful boot; a production image reports and exits.")

(defvar *image-build-info* (list :kind :prod :version +version+ :slynk nil :built-at nil)
  "What BUILD-IMAGE recorded about this image, as a plist.

`:KIND', `:VERSION', `:SLYNK' (whether Slynk was loaded when the image was
saved), and `:BUILT-AT' (a readable timestamp) are what --version prints.")

(defvar *debug-policy* :prod
  "The policy INSTALL-DEBUG-POLICY last installed: `:PROD' or `:DEBUG'.")

(defvar *start-function* nil
  "The function %RUN calls to mount the tree, or NIL for the driver's START.

A fault-injection test binds this to a function that installs the same P4 hook
the real driver installs and then signals a fault.  That exercises the image
entry's `--prod' fail-closed path and its `--debug' debugger path without a real
debugger or a fully mounted tree.  Production leaves this NIL, so the normal path
resolves STANDARD-DRIVER:START at call time (and therefore sees a redefinition).")

(defvar *debug-policy-installer* nil
  "A pre-P4 extension seam for the debug policy, or NIL.

P4's policy now lives in `EIKONAL.HARNESS.UTIL.DEBUG-POLICY`: the profile driver
installs its `*DEBUGGER-HOOK*` in `START` / `BOOT-TREE`, before the tree mounts,
so a boot failure itself reaches the debugger (see docs/debug-policy.md).  The
delivery does not replace that system; it only arranges the hook P4's policy
delegates to when `DSH_DEBUG` is off.  This variable remains for an image build
that wants to install an additional policy layer before boot: it is called once
with `:DEBUG' or `:PROD' and may return a zero-argument disposer.

The delivery deliberately does not name a P4 function here: the driver wiring is
the documented interface, so a change inside util/debug-policy does not require
this image to be rebuilt around it.")

(defun image-kind ()
  "The image kind this process was saved from, `:PROD' or `:DEV'."
  *image-kind*)

(defun image-build-info ()
  "The plist BUILD-IMAGE recorded for this image."
  (copy-list *image-build-info*))

(defun debug-policy ()
  "The debug policy the image installed, `:PROD' or `:DEBUG'."
  *debug-policy*)

(defun %abort-on-unhandled-condition (condition hook)
  "The production debugger hook: print CONDITION and stop the process.

HOOK is SBCL's second argument and is ignored.  A production image has no
debugger to enter, so an unhandled condition is a process failure with a
non-zero status, exactly what a supervisor expects."
  (declare (ignore hook))
  (format *error-output* "~&eikonal-harness: fatal: ~a~%" condition)
  (finish-output *error-output*)
  (sb-ext:exit :code 1 :abort t))

(defun install-debug-policy (policy)
  "Select POLICY (`:PROD' or `:DEBUG') and arrange the fallback debugger hook.

The one switch P4 owns is `EIKONAL.HARNESS.UTIL.DEBUG-POLICY:*DEBUG-POLICY*`,
read by the hook the profile driver installs before mounting the tree.  This
function does not replace that hook: it installs the hook P4's policy delegates to
when `DSH_DEBUG' is off — a fail-closed abort hook for `:PROD', SBCL's default
interactive debugger for `:DEBUG' — and then calls *DEBUG-POLICY-INSTALLER* when an
image build registered one.  The driver's own install therefore composes with the
image's `--debug'/`--prod' selection: off delegates to the selected fallback, on
invokes the debugger regardless.

Slynk belongs to the P4 policy too; START-SLYNK is the image's explicit path for
`--slynk', while the P4 policy may also start one when it is enabled.  Neither
can fail a boot."
  (unless (member policy '(:prod :debug))
    (error "debug policy must be :prod or :debug; got ~s" policy))
  (setf *debug-policy* policy)
  (if (eq policy :debug)
      (setf *debugger-hook* nil)
      (setf *debugger-hook* #'%abort-on-unhandled-condition))
  (let ((installer *debug-policy-installer*))
    (when installer
      (handler-case (funcall installer policy)
        (error (condition)
          (format *error-output*
                  "~&eikonal-harness: debug policy installer failed: ~a~%"
                  condition)
          (finish-output *error-output*)))))
  policy)

(defun start-slynk (port)
  "Start a Slynk server on PORT when this image contains Slynk.

Answers the server when one started and NIL otherwise.  A dev image built without
Slynk (or a production image, which never loads it) reports the absence and
continues: attachment is a convenience, not a boot requirement.  The Slynk API is
read by name rather than at read time so this system compiles without Slynk."
  (let ((package (find-package :slynk)))
    (unless package
      (format *error-output*
              "~&eikonal-harness: --slynk requested but this image has no Slynk; continuing without it~%")
      (finish-output *error-output*)
      (return-from start-slynk nil))
    (let ((create (find-symbol "CREATE-SERVER" package)))
      (unless (and create (fboundp create))
        (format *error-output*
                "~&eikonal-harness: package SLYNK has no CREATE-SERVER; continuing without it~%")
        (finish-output *error-output*)
        (return-from start-slynk nil))
      (handler-case
          (let ((server (funcall create :port port :dont-close t)))
            (format t "~&eikonal-harness: slynk listening on ~d~%" port)
            (force-output)
            server)
        (error (condition)
          (format *error-output*
                  "~&eikonal-harness: could not start Slynk on ~d: ~a~%"
                  port condition)
          (finish-output *error-output*)
          nil)))))

;;; ---------------------------------------------------------------------------
;;; Defaults the image kind supplies
;;; ---------------------------------------------------------------------------

(defun %policy-for (options)
  "The debug policy OPTIONS select.

An explicit `--debug' or `--prod' wins; otherwise a dev image defaults to the
debug policy and a production image to the production one."
  (cond ((getf options :debug) :debug)
        ((getf options :prod) :prod)
        ((eq *image-kind* :dev) :debug)
        (t :prod)))

(defun %hold-p (options)
  "Whether OPTIONS ask the image to stay alive after a successful boot.

`--hold' holds and `--once' exits; without either, a dev image in the debug policy
holds so a Slynk client has a process to attach to, and every other image exits."
  (cond ((getf options :hold) t)
        ((getf options :once) nil)
        (t (and (eq *image-kind* :dev) (eq (%policy-for options) :debug)))))

(defun %version-string ()
  "The one-line identity --version prints."
  (format nil "eikonal-harness ~a (~(~a~) image, SBCL ~a~@[ built ~a~])"
          +version+ *image-kind* (lisp-implementation-version)
          (getf *image-build-info* :built-at)))

(defun %hold ()
  "Stay alive until the process is signalled.

A held image is the attach target for Slynk; the driver's tree stays mounted, so
its services and sessions are the live objects a client sees."
  (format t "~&eikonal-harness: ready; holding (attach with Slynk, or stop with Ctrl-C/SIGTERM)~%")
  (force-output)
  (loop (sleep 60)))

;;; ---------------------------------------------------------------------------
;;; MAIN and the image toplevel
;;; ---------------------------------------------------------------------------

(defun %run (options)
  "Boot the tree OPTIONS describe and answer the process exit status."
  (let* ((policy (%policy-for options))
         (hold (%hold-p options))
         (start-options
           (handler-case (config-options options)
             (error (condition)
               (format *error-output* "~&eikonal-harness: configuration error: ~a~%"
                       condition)
               (finish-output *error-output*)
               (return-from %run 2)))))
    (install-debug-policy policy)
    (when (and (getf options :slynk-port) (not (getf options :no-slynk)))
      (start-slynk (getf options :slynk-port)))
    (format t "~&~a~%" (%version-string))
    (when (getf options :print-config)
      (let ((config (eikonal.harness.boot.standard-driver:resolve-config
                     start-options)))
        (format t "~&eikonal-harness: config ~s~%" config)))
    (force-output)
    (handler-case
        (let ((driver (funcall (or *start-function*
                                   #'eikonal.harness.boot.standard-driver:start)
                               start-options)))
          (unwind-protect
               (multiple-value-bind (rows inactive)
                   (eikonal.harness.boot.standard-driver:report driver)
                 (format t "~&eikonal-harness: booted image=~(~a~) policy=~(~a~) rows=~d inactive=~d~%"
                         *image-kind* policy rows inactive)
                 (force-output)
                 (cond (hold (%hold) 0)
                       ((zerop inactive) 0)
                       (t 1)))
            (eikonal.harness.boot.standard-driver:stop driver)))
      (error (condition)
        (format *error-output* "~&eikonal-harness: boot failed: ~a~%" condition)
        (finish-output *error-output*)
        (when (eq policy :debug)
          (invoke-debugger condition))
        1))))

(defun main (&optional (argv (rest sb-ext:*posix-argv*)))
  "The image entry: parse ARGV and answer a process exit status.

`--help' and `--version' answer before any configuration is read.  Everything
else resolves the configuration and boots the standard tree; see +USAGE+ for the
flags and the exit status."
  (let ((options (handler-case (parse-options argv)
                   (error (condition)
                     (format *error-output* "~&eikonal-harness: ~a~%" condition)
                     (finish-output *error-output*)
                     (return-from main 2)))))
    (cond ((getf options :help)
           (write-string +usage+)
           (finish-output)
           0)
          ((getf options :version)
           (format t "~&~a~%" (%version-string))
           (force-output)
           0)
          (t (%run options)))))

(defun entry-point ()
  "The toplevel SBCL saves as the executable's entry.

MAIN answers the status; this function guarantees the process leaves with it,
including when the user interrupts a held debug image."
  (let ((code (handler-case (main)
                (sb-sys:interactive-interrupt () 130)
                (error (condition)
                  (format *error-output* "~&eikonal-harness: fatal: ~a~%" condition)
                  1))))
    (finish-output)
    (finish-output *error-output*)
    (sb-ext:exit :code code :abort t)))
