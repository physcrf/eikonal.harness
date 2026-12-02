;;;; index.lisp --- mount the native session store inside a test tree
;;;;
;;;; The legacy seam was a Cordis plugin named `session-store'.  The native store
;;;; is a plain service the adapter mounts, provided under the same
;;;; consumer-visible key, so a test's `context-get' and protocol calls meet the
;;;; same object production code reaches through the tree's row.  The mapping
;;;; from the native keyword (`:session-store') to +SESSIONS-SERVICE-NAME+ lives
;;;; once, here, rather than in every fixture.

(in-package #:eikonal.harness.test-support.session-testkit)

(defun mount-native-session
    (ctx &optional (key eikonal.harness.native.session:+sessions-service-name+))
  "Mount a native session store over CTX and answer its fiber.

KEY is the consumer-visible service key; it defaults to the store's own
+SESSIONS-SERVICE-NAME+, which is the key the tree's row provides.  A case that
needs the instance resolves it with `(cordis:context-get CTX KEY)'."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services (list (eikonal.harness.native.session:make-session-store))
         :provide (list (cons :session-store key)))))
