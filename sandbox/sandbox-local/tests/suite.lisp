;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The selection seam is pinned per case (`:CHAIN', `:PLATFORM', `:PROBE-BWRAP'),
;;;; so what a case asserts does not depend on the host it runs on.  The one case
;;;; that does depend on the host — whether this machine can really run bubblewrap —
;;;; asserts whichever of the two honest outcomes applies, and says so.

(in-package #:dsh.sandbox.local/tests)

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
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun plug-provider (config)
  "A provider plugged into a fresh context with CONFIG, or the condition that refused it.

The error is a value, not a signal, because the configuration cases assert on the
refusal's type and wording.  Cordis records a startup failure on the fiber instead
of signalling out of the load, so a failed load is re-signalled by FIBER-AWAIT —
the mounting idiom the other service suites use — and a successful one is read back
from the context under the seam's own service name, where a class plugin's instance
lives (`context-plugin' itself answers the fiber)."
  (let ((ctx (cordis:make-context)))
    (handler-case
        (let ((fiber (cordis:context-plugin ctx 'local-sandbox-provider config)))
          (when (eq :failed (cordis:fiber-state fiber))
            (cordis:fiber-await fiber))
          (cordis:context-get ctx +sandbox-service-name+))
      (error (condition) condition))))

(defun make-provider (&key platform chain probe-bwrap config)
  "A plugged-in provider whose selection seam is pinned by the keyword arguments.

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
  "The provider CTX registered under the seam's own service name."
  (cordis:context-get ctx +sandbox-service-name+))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'sandbox-local-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness local process-sandbox backend Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness local process-sandbox backend test suite failed."))
    passed))
