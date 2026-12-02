;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the data form through its own package and the hub protocol
;;;; through the native protocol's: the domain API, the unit and descriptor
;;;; vocabulary, and the hub's conditions are all native names.  The
;;;; fixture is the composition root of the native stack — the storage hub, the
;;;; native JSON backend, and the domain service — so the compat bridge's mount
;;;; helpers and the two backend constructors are imported by name.
;;;;
;;;; CORDIS stays qualified, as the sibling native suites keep it: the fixture
;;;; builds a context, and the change recorder listens on its event bus, because
;;;; that is where a deployment's consumers listen too.

(defpackage #:eikonal.harness.native.storage-domain/tests
  (:use #:cl
        #:fiveam
        #:eikonal.harness.native.storage-protocol
        #:eikonal.harness.native.storage-domain)
        (:import-from #:eikonal.harness.native.config
          #:schema-any
          #:schema-is
          #:schema-number
          #:schema-object
          #:schema-required
          #:schema-step
          #:schema-string)
  (:import-from #:eikonal.harness.native.compat
                #:emitter-capability
                #:host-service
                #:native-context-plugin)
  (:import-from #:eikonal.harness.native.storage
                #:make-storage-hub)
  (:import-from #:eikonal.harness.native.storage-json
                #:make-storage-json-service)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export #:run-tests))
