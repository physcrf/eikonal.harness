;;;; profile-context.lisp --- what a profile launcher tells the boot
;;;;
;;;; Port of `profile-context.ts` from `packages/boot/app-boot`.
;;;;
;;;; A launcher that boots a profile hands the boot a description of where the
;;;; profile lives and what the command line asked for; this file turns that
;;;; description into the patch layers the boot applies.  Nothing here reads the
;;;; loader: the patches are returned detached, and applying them is the caller's
;;;; RECONCILE-PROFILE-PATCHES call.
;;;;
;;;; One field of the original has no counterpart:
;;;;
;;;;   ProfileContext.packageManager
;;;;     An npm invocation a packaged application supplies instead of a PATH
;;;;     executable.  It exists to run package operations, which this port has no
;;;;     package manager to perform.

(in-package #:eikonal.harness.boot.app-boot)

(alexandria:define-constant +telemetry-row-id+ "session-telemetry-otel"
  :test #'equalp
  :documentation "The row the telemetry opt-out switch disables.")

(defstruct (profile-context
            (:constructor make-profile-context
                (&key name dir patch-path install-anchor cwd home
                      (started-bundles '()) (overlays '()) telemetry-disabled-env)))
  "Current profile facts; scheduling and mutation belong to their callers.

CWD and STARTED-BUNDLES are carried for the launcher and read by nothing here:
the first is the directory the boot was invoked from, the second the bundle
packages used to start the process before any persisted edits."
  (name nil :type string)
  (dir nil :type string)
  (patch-path nil :type string)
  (install-anchor nil :type string)
  (cwd nil :type string)
  (home nil :type string)
  (started-bundles '() :type list)
  ;; Parsed command-line overlays, applied above the profile and home patches.
  (overlays '() :type list)
  ;; The launch-time `DSH_TELEMETRY_DISABLED` value; NIL when unset.
  (telemetry-disabled-env nil))

(defun resolve-telemetry-patch (disabled-env has-row)
  "Resolve the telemetry opt-out switch into its boot patch, or NIL.

ANY non-empty value, including `0` and `false`, disables: a privacy switch
prefers off-by-mistake over on-by-mistake.  A composition without the telemetry
row exports nothing, so the switch is then trivially satisfied and no patch is
generated -- a custom profile need not mount telemetry to run with the switch set."
  (when (and has-row (not (equal (or disabled-env "") "")))
    (list :id +telemetry-row-id+ :disabled t)))

(defun read-profile-patches (bin-name context &optional initial-profile)
  "Read the current bundle and user layers with the launch-time overlays.

CONTEXT is the launcher's PROFILE-CONTEXT.  INITIAL-PROFILE, when supplied, is an
already loaded startup profile whose own patches are used instead of re-reading
the profile's patch file.  The result is a detached ordered patch list; this
function does not touch the loader."
  (let ((profile (or initial-profile
                     (load-profile-directory bin-name
                                             (profile-context-dir context)
                                             (profile-context-install-anchor context)
                                             :user-layer nil)))
        (patches '()))
    (dolist (layer (profile-layers profile))
      (dolist (patch (profile-layer-patches layer))
        (push (cosmokit:clone patch) patches)))
    ;; A loaded profile has already read its own layer, so the file is only read
    ;; when no profile was supplied.
    (dolist (patch (if initial-profile
                       (profile-patches initial-profile)
                       (load-optional-patches bin-name (profile-context-patch-path context))))
      (push (cosmokit:clone patch) patches))
    (dolist (patch (load-optional-patches
                    bin-name (eikonal.harness.util.home-paths:join-path (profile-context-home context)
                                                            +profile-patch-filename+)))
      (push (cosmokit:clone patch) patches))
    (dolist (patch (profile-context-overlays context))
      (push (cosmokit:clone patch) patches))
    (setf patches (nreverse patches))
    (let ((telemetry
           (resolve-telemetry-patch
            (profile-context-telemetry-disabled-env context)
            (some (lambda (row) (equal (getf row :id) +telemetry-row-id+))
                  (compose-entries (list patches))))))
      (if telemetry (nconc patches (list telemetry)) patches))))
