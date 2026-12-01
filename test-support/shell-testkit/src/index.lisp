;;;; index.lisp --- mount the native bash execution seam inside a test tree

(in-package #:eikonal.harness.test-support.shell-testkit)

(defun mount-native-shell
    (ctx executor &optional (key eikonal.harness.native.shell:+shell-service-name+))
  "Mount the native bash executor EXECUTOR over CTX and answer (VALUES EXECUTOR FIBER).

EXECUTOR is a native service instance — normally a subclass of
EIKONAL.HARNESS.NATIVE.SHELL:SHELL-EXECUTOR — whose own service name is what the
native context knows it by.  The adapter's `:provide' entry maps that name onto
KEY, the symbol +SHELL-SERVICE-NAME+ by default, which is the key a consumer
resolves and the one the legacy providers register under.  A fixture that used to
mount a Cordis service directly calls this instead; its `context-get' and protocol
calls meet the same object production code would.

KEY is an argument rather than a constant read here so a case can mount the seam
under its own key without depending on the production spelling."
  (let ((name (eikonal.harness.native.service:service-name executor)))
    (unless name
      (error "mount-native-shell: ~a has no service name; construct it with :NAME"
             executor))
    (values
     executor
     (cordis:context-plugin
      ctx 'eikonal.harness.native.compat:native-context-plugin
      (list :services (list executor)
            :provide (list (cons name key)))))))
