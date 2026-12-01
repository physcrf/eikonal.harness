;;;; index.lisp --- mount the native filesystem seam inside a test tree

(in-package #:eikonal.harness.test-support.fs-testkit)

(defun mount-native-fs
    (ctx filesystem &optional (key eikonal.harness.native.fs:+fs-service-name+))
  "Mount the native filesystem service FILESYSTEM over CTX and answer
\(VALUES FILESYSTEM FIBER).

FILESYSTEM is a native service instance — normally a subclass of
EIKONAL.HARNESS.NATIVE.FS:FILE-SYSTEM — whose own service name is what the native
context knows it by.  The adapter's `:provide' entry maps that name onto KEY, the
string +FS-SERVICE-NAME+ by default, which is the key a consumer resolves and the
one the legacy providers register under.  A fixture that used to mount a Cordis
plugin directly calls this instead; its `context-get' and protocol calls meet the
same object production code would.

KEY is an argument rather than a constant read here so a case can mount the seam
under its own key without depending on the production spelling."
  (let ((name (eikonal.harness.native.service:service-name filesystem)))
    (unless name
      (error "mount-native-fs: ~a has no service name; construct it with :NAME"
             filesystem))
    (values
     filesystem
     (cordis:context-plugin
      ctx 'eikonal.harness.native.compat:native-context-plugin
      (list :services (list filesystem)
            :provide (list (cons name key)))))))
