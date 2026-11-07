;;;; package.lisp --- test package
;;;;
;;;; CORDIS and EIKONAL.HARNESS.SETTINGS.SETTINGS are used rather than qualified: every case
;;;; mounts the memory provider and the service under test, and reaches the
;;;; settings seam by the `settings' symbol a consumer would.  The module under
;;;; test is used so its service name and operations read unqualified, as a
;;;; consumer in the harness would spell them.

(defpackage #:eikonal.harness.core.agent-default-model/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.settings.settings #:eikonal.harness.core.agent-default-model)
  (:export #:run-tests))
