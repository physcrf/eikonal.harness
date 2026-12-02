;;;; index.lisp --- mount the native web seam inside a test tree

(in-package #:eikonal.harness.test-support.web-testkit)

(defun mount-native-web (ctx &optional configuration)
  "Mount the native web seam over CTX and answer (VALUES WEB FIBER).

CONFIGURATION is the row's own config plist, whose two provider pins ACTIVATE
resolves.  The service is constructed with the registering context and the
configuration, then provided under the consumer-visible
EIKONAL.HARNESS.NATIVE.WEB:+WEB-SERVICE-NAME+ — the native package's own symbol
that the adapter's mapping and every consumer import name — so a test's
`context-get' and protocol calls meet the same object the tree gives production
code.  A test that previously mounted the ported `web-runtime' plugin calls this
instead."
  (let ((web (eikonal.harness.native.web:make-web-runtime
              :context ctx
              :configuration configuration)))
    (values web
            (cordis:context-plugin
             ctx 'eikonal.harness.native.compat:native-context-plugin
             (list :services (list web)
                   :provide (list (cons :web-runtime
                                        eikonal.harness.native.web:+web-service-name+)))))))
