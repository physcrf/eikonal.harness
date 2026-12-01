;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The native package is used, not imported from: the service, its snapshot
;;;; vocabulary, and the archive-admission helpers are resolved by the names a
;;;; consumer would read, and the service key is the one re-exported legacy
;;;; symbol so the fixture's `:provide' mapping and the tests' reads meet the same
;;;; key production consumers do.
;;;;
;;;; CORDIS is used, as the sibling native suites use it, because the fixtures
;;;; mount the adapter plugin and read services through the tree and none of its
;;;; exported names collide with the module's.

(defpackage #:eikonal.harness.native.jobs/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.native.jobs)
  (:export #:run-tests))
