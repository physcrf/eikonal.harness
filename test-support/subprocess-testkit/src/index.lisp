;;;; index.lisp --- mount the native local subprocess backend inside a test tree

(in-package #:eikonal.harness.test-support.subprocess-testkit)

(defun mount-native-subprocess
    (ctx runtime &optional (key +subprocess-service-name+))
  "Mount the native subprocess service RUNTIME over CTX and answer
\(VALUES RUNTIME FIBER).

RUNTIME is a native service instance — normally
EIKONAL.HARNESS.NATIVE.SUBPROCESS-LOCAL:LOCAL-SUBPROCESS-RUNTIME or a subclass of
it — whose own service name is what the native context knows it by.  The adapter's
`:provide' entry maps that name onto KEY, the symbol +SUBPROCESS-SERVICE-NAME+ by
default, which is the key a consumer resolves and the one the source base class
pinned itself to.  A fixture that used to mount the Cordis plugin directly calls
this instead; its `context-get' and protocol calls meet the same object production
code would.

KEY is an argument rather than a constant read here so a case can mount the seam
under its own key without depending on the production spelling."
  (let ((name (eikonal.harness.native.service:service-name runtime)))
    (unless name
      (error "mount-native-subprocess: ~a has no service name" runtime))
    (values
     runtime
     (cordis:context-plugin
      ctx 'eikonal.harness.native.compat:native-context-plugin
      (list :services (list runtime)
            :provide (list (cons name key)))))))

(defun make-native-subprocess (ctx &key (internals nil internals-supplied-p)
                                    spill-dir)
  "Construct the native local subprocess backend and mount it over CTX.

Answers \(VALUES RUNTIME FIBER).  INTERNALS is the backend's test seam plist and
defaults to `(:SPILL-DIR SPILL-DIR)', which is what every source fixture set after
mounting; passing INTERNALS overrides that spelling whole."
  (let ((runtime
          (eikonal.harness.native.subprocess-local:make-local-subprocess-runtime
           :internals (if internals-supplied-p
                          internals
                          (list :spill-dir spill-dir)))))
    (mount-native-subprocess ctx runtime)))
