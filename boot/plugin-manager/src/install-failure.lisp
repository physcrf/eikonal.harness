;;;; install-failure.lisp --- what a failed package run was
;;;;
;;;; Port of `packages/boot/plugin-manager/src/install-failure.ts`.  A package
;;;; manager names its failures with stable `ERR_PNPM_*` codes and the runtime
;;;; names its errno conditions, and both reach a run's captured tail whatever the
;;;; locale, so the classification reads the text rather than the message a person
;;;; would see.
;;;;
;;;; The order the patterns are tested in is the order they decide: the specific
;;;; codes first, and the generic network family last, because a fetch failure
;;;; prints both its own code and the errno underneath it.
;;;;
;;;; One field of the original's facts has no counterpart:
;;;;
;;;;   InstallFailureFacts.cause
;;;;     The spawn error object, read for its `code` field.  A Common Lisp
;;;;     condition carries no errno field, and this port has no subprocess layer to
;;;;     define one, so the caller passes the name it saw as CAUSE-CODE.

(in-package #:eikonal.harness.boot.plugin-manager)

(deftype install-failure-kind ()
  "How a failed package run failed."
  '(member :pnpm-missing :timeout :not-found :no-matching-version :network
           :disk-full :permission :build-blocked :integrity :unknown))

(defparameter +log-kinds+
  (list (cons :build-blocked
              (cl-ppcre:create-scanner "ERR_PNPM_IGNORED_BUILDS|Ignored build scripts"))
        (cons :not-found
              (cl-ppcre:create-scanner "ERR_PNPM_FETCH_404|\\bE404\\b|404 Not Found|Not Found - GET"))
        (cons :no-matching-version
              (cl-ppcre:create-scanner "ERR_PNPM_NO_MATCHING_VERSION|\\bETARGET\\b|No matching version"))
        (cons :disk-full
              (cl-ppcre:create-scanner "\\bENOSPC\\b|no space left on device"
                                       :case-insensitive-mode t))
        (cons :permission
              (cl-ppcre:create-scanner "\\bEACCES\\b|\\bEPERM\\b|permission denied"
                                       :case-insensitive-mode t))
        (cons :integrity
              (cl-ppcre:create-scanner "ERR_PNPM_TARBALL_INTEGRITY|ERR_PNPM_BAD_TARBALL_SIZE|\\bEINTEGRITY\\b"))
        (cons :network
              (cl-ppcre:create-scanner
               "\\bENOTFOUND\\b|\\bECONNRESET\\b|\\bETIMEDOUT\\b|\\bECONNREFUSED\\b|\\bEAI_AGAIN\\b|ERR_PNPM_META_FETCH_FAIL|ERR_PNPM_FETCH_5\\d\\d|ERR_PNPM_FETCH_TIMEOUT|socket hang up|Could not resolve host|unable to access")))
  "Patterns in the order they decide: a specific code before the generic network family.

The two that the original writes with the `i` flag are compiled case-insensitively,
because a host reports a full disk or a refused permission in its own wording.")

(defun classify-install-failure (log &key cause-code timed-out)
  "Classify a failed package run from how it ended and what it printed.

LOG is the output tail the failure reports, CAUSE-CODE the errno name of a spawn
failure that kept the run from starting, and TIMED-OUT whether the run outlived
its bound.  Answers the kind, `:UNKNOWN` when nothing in the facts names one."
  (cond (timed-out :timeout)
        ((and cause-code (string= cause-code "ENOENT")) :pnpm-missing)
        (t (loop for (kind . pattern) in +log-kinds+
                 when (cl-ppcre:scan pattern log)
                   return kind
                 finally (return :unknown)))))
