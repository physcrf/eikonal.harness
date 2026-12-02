;;;; index.lisp --- which entry the co-shipped helper runtime dispatches
;;;;
;;;; Port of the decision in `packages/ssh/ssh-helper-runtime/src/index.ts': one
;;;; private bootstrap dispatches the co-shipped helper, the PTC process entry, or a
;;;; selected subprocess runner, depending on the environment it was started with.
;;;;
;;;; Differences from the original:
;;;;   The packaged-executable requirement is not checked
;;;;     The original refuses outside a Node single-executable application and rewrites
;;;;     the Landlock native module's resolution.  A Lisp image has no SEA and no Landlock
;;;;     addon, so only the selection — the part every port can share — is here, and the
;;;;     refusal message stays as a constant for the caller that does have one.
;;;;   Selection is a value
;;;;     `HELPER-RUNTIME-ENTRY' answers `(:entry :helper)', `(:entry :ptc)', or
;;;;     `(:entry :runner :selection S)', and names the variables the dispatcher must
;;;;     unset so a child process cannot inherit the choice.

(in-package #:eikonal.harness.native.ssh-helper-runtime)

(alexandria:define-constant +ptc-entry-variable+ "DSH_PTC_RUNTIME_NODE"
  :test #'equalp
  :documentation "Set to `1' to dispatch the PTC runtime's process entry.")

(alexandria:define-constant +runner-entry-variable+ "DSH_SUBPROCESS_RUNNER"
  :test #'equalp
  :documentation "Set to a runner name to dispatch the subprocess runner.")

(alexandria:define-constant +helper-not-packaged-message+ "SSH helper runtime must run from its packaged executable"
  :test #'equalp
  :documentation "The refusal an unpackaged bootstrap answers.")

(defun %env (environment name)
  (let ((entry (assoc name environment :test #'equal)))
    (and entry (cdr entry))))

(defun helper-runtime-entry (environment)
  "The entry one helper bootstrap dispatches.

The PTC variable wins over a selected runner, which wins over the SSH helper, which is
the default.  Both selection variables are consumed: they are removed from the
environment before the entry runs, so no child process inherits the choice."
  (cond
    ((equal (%env environment +ptc-entry-variable+) "1")
     (list :entry :ptc))
    ((let ((selection (%env environment +runner-entry-variable+)))
       (and selection (plusp (length selection))))
     (list :entry :runner :selection (%env environment +runner-entry-variable+)))
    (t (list :entry :helper))))

(defun helper-runtime-consumed-variables ()
  "The environment variables a dispatch removes."
  (list +ptc-entry-variable+ +runner-entry-variable+))
