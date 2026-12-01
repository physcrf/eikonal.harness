;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.native.ptc-runtime/tests)

(def-suite ptc-runtime-suite
  :description "The PTC execution seam: its exclusion tables, its registration, and its contract.")

(in-suite ptc-runtime-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------
;;; The source mounted its stub as a Cordis service whose base class pinned the
;;; `ptcRuntime' name.  The native stub is a plain native service, so the shared
;;; testkit mounts it through the compat adapter and maps its own service name onto
;;; +PTC-RUNTIME-SERVICE-NAME+ — the key a consumer reads.  The rest of the suite
;;; therefore reads the same key the source did.

(defun boot ()
  "Mount a fresh stub runtime and answer (VALUES CTX FIBER)."
  (let ((ctx (cordis:make-context)))
    (values
     ctx
     (nth-value 1
                (eikonal.harness.test-support.ptc-runtime-testkit:mount-native-ptc-runtime
                 ctx (make-instance 'stub-runtime))))))

(defun runtime-of (ctx)
  "The PTC runtime CTX provides, read by the name a consumer would use."
  (cordis:context-get ctx +ptc-runtime-service-name+))

(defun %without (plist &rest keys)
  "PLIST without the entries KEYS name, in order."
  (loop for (key value) on plist by #'cddr
        unless (member key keys) collect key and collect value))

(defun callables (&rest pairs)
  "A namespace's callable members, as the EQUAL table the seam takes.

PAIRS alternates a callable name and the function it names.  A table rather than a
plist because the keys are arbitrary strings the program spells, which is why the
seam's own contract says `__proto__' and `constructor' are ordinary entries."
  (let ((table (make-hash-table :test #'equal)))
    (loop for (name function) on pairs by #'cddr
          do (setf (gethash name table) function))
    table))

(defun namespace (global functions &optional error-class)
  "One binding namespace over GLOBAL, exposing FUNCTIONS.

ERROR-CLASS is stated only when the caller declares one, the way the original's
optional member is absent rather than undefined."
  (list* :global global :functions functions
         (when error-class (list :error-class error-class))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests ptc-runtime-suite "Native harness PTC execution seam")
