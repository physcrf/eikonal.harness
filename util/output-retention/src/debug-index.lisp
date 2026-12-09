;;;; index.lisp --- the dev image's :debug policy hook
;;;;
;;;; The P4 roadmap asks for one switch: in the dev image, an unhandled condition
;;;; reaches the debugger, and Slynk starts when the host has it; in production
;;;; nothing changes.  `DSH_DEBUG` is the switch, `*DEBUG-POLICY*` is its Lisp
;;;; spelling, and INSTALL-DEBUG-POLICY is the one boot call.
;;;;
;;;; The hook is installed in every boot, but when the policy is off it delegates
;;;; to the `*DEBUGGER-HOOK*` it replaced.  That is what keeps production exactly
;;;; as it was: a SBCL started with `--disable-debugger` still gets its exit hook,
;;;; and a REPL started without one still enters the debugger as usual.  Only the
;;;; enabled policy changes the answer, and only for unhandled conditions —
;;;; handler-case, handler-bind, and the harness's own restart recovery are
;;;; untouched.
;;;;
;;;; Slynk is optional.  The dev image may carry it; this system does not depend
;;;; on it.  MAYBE-START-SLYNK looks the system up under ASDF and is a no-op when
;;;; the host has none, so a production build without Slynk cannot fail because
;;;; of this file.

(in-package #:eikonal.harness.util.debug-policy)

(defparameter +debug-environment-variable+ "DSH_DEBUG"
  "The environment variable that enables the dev image's debug policy.")

(defparameter *debug-policy* :auto
  "The current debug policy.

`:auto` reads `DSH_DEBUG`; T (or `:ON`/`:DEBUG`) enables the debugger hook; NIL (or
`:OFF`) disables it and delegates to the previous hook.  The value is read on
every dispatch, so a REPL can toggle it without reinstalling the hook.")

(defparameter *debug-slynk-port* 4005
  "The port MAYBE-START-SLYNK listens on when the policy is enabled.")

(defparameter *debug-policy-installed-p* nil
  "Whether INSTALL-DEBUG-POLICY has installed the global hook.")

(defparameter *debug-policy-previous-hook* nil
  "The `*DEBUGGER-HOOK*` INSTALL-DEBUG-POLICY replaced, restored by uninstall.")

(defun %environment-truthy-p (name)
  "Whether environment variable NAME states an affirmative value.

Absence, the empty string, `0`, `false`, `no`, and `off` are false; anything else
is true.  The comparison is case-insensitive and trims surrounding whitespace, so
`DSH_DEBUG=1`, `DSH_DEBUG=yes`, and `DSH_DEBUG=TRUE` all enable the policy."
  (let ((value (uiop:getenv name)))
    (and value
         (let ((trimmed (string-trim '(#\Space #\Tab #\Newline #\Return)
                                     value)))
           (and (plusp (length trimmed))
                (not (member (string-downcase trimmed)
                             '("0" "false" "no" "off")
                             :test #'string=)))))))

(defun debug-policy-enabled-p (&optional (policy *debug-policy*))
  "Whether POLICY enables the debugger hook.

`:auto` is the only policy that reads the environment; a caller passing T, NIL,
`:ON`, `:OFF`, `:DEBUG`, or `:PRODUCTION` gets that answer directly.  An unknown
value is treated as `:auto`, because a typo must not silently turn the dev image's
debugger off."
  (case policy
    ((t :on :debug :enabled) t)
    ((nil :off :production :disabled) nil)
    (otherwise (%environment-truthy-p +debug-environment-variable+))))

(defun debug-policy-action (&key (policy *debug-policy*) (enabled nil enabled-p))
  "The action one dispatch takes: `:INVOKE-DEBUGGER` or `:DELEGATE`.

This is the pure decision the test toggles.  ENABLED, when supplied, overrides the
policy read so a caller can force either arm without touching a global."
  (if (if enabled-p enabled (debug-policy-enabled-p policy))
      :invoke-debugger
      :delegate))

(eikonal.harness.util.closed-set:define-closed-set +debug-policy-actions+
    debug-policy-action-p
  (:invoke-debugger :delegate))

(eikonal.harness.util.closed-set:define-closed-dispatch %debug-policy-action-dispatch
    (action condition previous-hook invoke) +debug-policy-actions+
  (:invoke-debugger (funcall invoke condition))
  (:delegate
   (if previous-hook
       (funcall previous-hook condition previous-hook)
       (funcall invoke condition))))

(defun debug-policy-dispatch (condition previous-hook &key (invoke #'invoke-debugger))
  "Run one `*DEBUGGER-HOOK*` dispatch under the current policy.

Enabled, INVOKE receives CONDITION.  Disabled, PREVIOUS-HOOK receives CONDITION and
itself — the standard `*DEBUGGER-HOOK*` protocol — so the image keeps whatever
behaviour it had before this system was loaded."
  (%debug-policy-action-dispatch (debug-policy-action)
                                  condition previous-hook invoke))

(defun maybe-start-slynk (&key (port *debug-slynk-port*))
  "Start Slynk on PORT when the host carries it, answering T or NIL.

This is deliberately silent about a missing Slynk: the dev image's debugger hook
works without it, and a production image must not fail to boot because a
development server is absent.  A load or start failure is also answered NIL; the
debugger hook is already installed, so the image is still debuggable."
  (handler-case
      (let* ((asdf-package (find-package :asdf))
             (find-system (and asdf-package (find-symbol "FIND-SYSTEM" asdf-package)))
             (load-system (and asdf-package (find-symbol "LOAD-SYSTEM" asdf-package))))
        (unless (and find-system (fboundp find-system)
                     (funcall find-system :slynk nil))
          (return-from maybe-start-slynk nil))
        (unless (find-package :slynk)
          (funcall load-system :slynk))
        (let* ((package (find-package :slynk))
               (create (and package (find-symbol "CREATE-SERVER" package))))
          (when (and create (fboundp create))
            (funcall create :port port :dont-close t)
            t)))
    (error () nil)))

(defun install-debug-policy (&key (policy *debug-policy*) (invoke #'invoke-debugger)
                                  (start-slynk t) (port *debug-slynk-port*))
  "Install the debugger hook for POLICY, starting Slynk when it is enabled.

The first call remembers the hook it replaces; later calls replace the hook again
but keep that original, so repeated boots do not chain delegations.  Answers
`(VALUES ENABLED INSTALLED)`."
  (setf *debug-policy* policy)
  (unless *debug-policy-installed-p*
    (setf *debug-policy-previous-hook* *debugger-hook*))
  (setf *debug-policy-installed-p* t
        *debugger-hook*
        (lambda (condition previous-hook)
          (debug-policy-dispatch condition previous-hook :invoke invoke)))
  (when (and start-slynk (debug-policy-enabled-p))
    (maybe-start-slynk :port port))
  (values (debug-policy-enabled-p) *debug-policy-installed-p*))

(defun uninstall-debug-policy ()
  "Restore the `*DEBUGGER-HOOK*` that INSTALL-DEBUG-POLICY replaced.

Answers T when a hook was installed and is gone, NIL otherwise.  The test uses it
to avoid leaking a fake hook into later suites."
  (when *debug-policy-installed-p*
    (setf *debugger-hook* *debug-policy-previous-hook*
          *debug-policy-previous-hook* nil
          *debug-policy-installed-p* nil
          ;; The policy value goes back to :auto as well: leaving a test's
          ;; forced T here would make a later suite's unhandled condition enter
          ;; the debugger after the hook is gone.
          *debug-policy* :auto)
    t))
