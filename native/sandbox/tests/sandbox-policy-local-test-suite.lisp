;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The selection seam is pinned per case (`:CHAIN', `:PLATFORM', `:PROBE-BWRAP'),
;;;; so what a case asserts does not depend on the host it runs on.  The one case
;;;; that does depend on the host — whether this machine can really run bubblewrap —
;;;; asserts whichever of the two honest outcomes applies, and says so.
;;;;
;;;; Difference from the source suite:
;;;;
;;;;   The module is mounted as a native service
;;;;     The source loaded the Cordis class plugin `local-sandbox-provider' with its
;;;;     config.  Here the fixture constructs MAKE-LOCAL-SANDBOX-PROVIDER from the
;;;;     row's configuration and mounts it through NATIVE-CONTEXT-PLUGIN, whose
;;;;     `:provide' alist publishes the instance under the sandbox seam's exact
;;;;     service key — the counterpart of the native base class pinning its service
;;;;     name to `sandbox'.  HOST-SERVICE is the read a consumer performs, and
;;;;     disposing the mount's fiber withdraws the key.
;;;;
;;;;   The class is not the seam's SANDBOX-PROVIDER
;;;;     The seam's abstract class is a `cordis:service', so inheriting it would be
;;;;     activated twice once the native host provides the instance.  The native
;;;;     class implements the SANDBOX-CONFINE generic directly; the cases assert
;;;;     behavior, not the supertype.
;;;;
;;;;   A refused configuration is unwrapped from the adapter's activation failure
;;;;     The native service resolves its configuration in ACTIVATE, so the native
;;;;     context wraps the provider's refusal in SERVICE-ACTIVATION-FAILED before the
;;;;     Cordis fiber records it.  ACTIVATION-CAUSE peels that wrapper off so the
;;;;     cases still assert the provider's own condition and wording.

(in-package #:eikonal.harness.native.sandbox-local/tests)

(def-suite sandbox-local-suite
  :description "The local process-sandbox provider: its bubblewrap profile, its runner selection, its facts, its configuration refusals, and its fail-closed wrap.")

(in-suite sandbox-local-suite)

;;; ---------------------------------------------------------------------------
;;; Structure assertions
;;; ---------------------------------------------------------------------------

(defun same (a b)
  "Whether A and B hold the same structure.

EQUAL does not compare general vectors element-wise, so an argv would never match;
strings it already compares character by character, so only vectors and conses
recurse."
  (cond ((and (vectorp a) (vectorp b))
         (and (= (length a) (length b))
              (loop for index from 0 below (length a)
                    always (same (aref a index) (aref b index)))))
        ((and (consp a) (consp b))
         (and (= (length a) (length b))
              (loop for left in a
                    for right in b
                    always (same left right))))
        (t (equal a b))))

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether it signalled an error naming FRAGMENT."
  (handler-case (progn (funcall thunk) nil)
    (error (condition)
      (and (search fragment (princ-to-string condition)) t))))

;;; ---------------------------------------------------------------------------
;;; Scratch paths
;;; ---------------------------------------------------------------------------
;;; The one case that needs a real path needs one that is unique per process and
;;; gone afterwards.  A directory is made through MAKE-SCRATCH-DIR-NAME, which
;;; remembers it, and RUN-TESTS removes everything remembered once the run is
;;; over.  A path that is NOT a directory (a symlink) is made through
;;; MAKE-SCRATCH-PATH and removed by its case.

(defparameter *scratch-counter* 0
  "How many scratch paths this process has made, for unique names.")

(defparameter *scratch-roots* '()
  "Every scratch root this process has made and not yet removed.")

(defun make-scratch-path (prefix)
  "A fresh unique path under the platform temporary area, named with PREFIX."
  (merge-pathnames (format nil "~a-~d-~d" prefix (sb-posix:getpid)
                           (incf *scratch-counter*))
                   (uiop:temporary-directory)))

(defun make-scratch-dir-name ()
  "A fresh empty directory under the platform temporary area, as a string with no
trailing separator — the spelling a caller names as a workspace root."
  (let ((directory (uiop:ensure-directory-pathname
                    (make-scratch-path "dsh-sandbox-local"))))
    (ensure-directories-exist directory)
    (push directory *scratch-roots*)
    (string-right-trim "/" (namestring directory))))

(defun remove-scratch-roots ()
  "Remove every scratch root this process made, ignoring one that is already gone."
  (dolist (root (shiftf *scratch-roots* '()))
    (ignore-errors
      (uiop:delete-directory-tree root :validate t :if-does-not-exist :ignore))))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun activation-cause (condition)
  "CONDITION with the host's native-context activation wrapper peeled away.

The native service resolves its configuration in ACTIVATE and signals the
provider's own refusal; the host's native context start wraps that in
SERVICE-ACTIVATION-FAILED before the Cordis fiber records it.  A configuration case
unwraps back to the condition the source suite asserted."
  (if (typep condition 'service-activation-failed)
      (activation-cause (service-activation-failed-cause condition))
      condition))

(defun mount-fiber (config)
  "Mount a local-sandbox-provider with CONFIG and answer (VALUES CTX FIBER).

The provider is constructed from CONFIG, the row's own configuration, and mounted
with a `:provide' alist mapping its native service key to the sandbox seam's own
key.  That mapping is what makes the instance reachable under the seam's key,
exactly as the native base class's pinned service name did, and disposing the
fiber withdraws it."
  (let ((ctx (host:make-context)))
    (values
     ctx
     (host:context-mount-bundle ctx (list (make-local-sandbox-provider
                                           :configuration
                                           (eikonal.harness.native.sandbox-local:make-local-sandbox-provider-config
                                            config)))
                            :provide (list (cons :local-sandbox-provider
                                 +sandbox-service-name+))))))

(defun mount-provider (config)
  "Mount a provider with CONFIG and answer (VALUES CTX FIBER PROVIDER)."
  (multiple-value-bind (ctx fiber) (mount-fiber config)
    (values ctx fiber
            (host:host-service ctx +sandbox-service-name+))))

(defun plug-provider (config)
  "A provider mounted with CONFIG, or the condition that refused it.

The error is a value, not a signal, because the configuration cases assert on the
refusal's type and wording.  Cordis records a startup failure on the fiber instead
of signalling out of the mount, so a failed mount is re-signalled by FIBER-AWAIT —
the mounting idiom the other service suites use — and a successful one is read back
through HOST-SERVICE.  The adapter's wrapper is peeled off so a case sees the
provider's own refusal, as the source fixture did."
  (handler-case
      (multiple-value-bind (ctx fiber) (mount-fiber config)
        (when (eq :failed (host:fiber-state fiber))
          (host:fiber-await fiber))
        (host:host-service ctx +sandbox-service-name+))
    (error (condition) (activation-cause condition))))

(defun make-provider (&key platform chain probe-bwrap config)
  "A mounted provider whose selection seam is pinned by the keyword arguments.

PLATFORM, CHAIN, and PROBE-BWRAP are the `:PLATFORM', `:CHAIN', and `:PROBE-BWRAP'
internals; a case that states none of them leaves the host's own answer in place."
  (let ((provider (plug-provider config)))
    (is (typep provider 'local-sandbox-provider))
    (setf (local-sandbox-provider-internals provider)
          (list :platform platform :chain chain :probe-bwrap probe-bwrap))
    provider))

(defun confine (provider &key (mode :read-only) (workspace-root "/workspace")
                              (argv #("bash" "-c" "true")))
  "CONFINE ARGV under the policy MODE and WORKSPACE-ROOT name."
  (sandbox-confine provider argv (list :mode mode :workspace-root workspace-root)))

;;; ---------------------------------------------------------------------------
;;; The service the row mounts
;;; ---------------------------------------------------------------------------

(defun service-provider (ctx)
  "The provider CTX publishes under the seam's own service name."
  (host:host-service ctx +sandbox-service-name+))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests sandbox-local-suite "Harness local process-sandbox backend Common Lisp port")
