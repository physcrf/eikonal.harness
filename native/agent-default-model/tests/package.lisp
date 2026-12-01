;;;; package.lisp --- test package
;;;;
;;;; CORDIS and EIKONAL.HARNESS.NATIVE.SETTINGS are used rather than qualified: every
;;;; case mounts the service under test and reaches the settings seam by the
;;;; `settings' symbol a consumer would.  The module under test is used so its
;;;; service name and operations read unqualified, as a consumer in the harness
;;;; would spell them.
;;;;
;;;; The compat bridge is imported only for HOST-SERVICE, which is how a fixture
;;;; resolves the settings instance the composition supplies; the service under
;;;; test is constructed by the fixture and provided by nothing.

(defpackage #:eikonal.harness.native.agent-default-model/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.native.settings
        #:eikonal.harness.native.agent-default-model)
  (:import-from #:eikonal.harness.native.compat
                #:host-service)
  (:export #:run-tests))
