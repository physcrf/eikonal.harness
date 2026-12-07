(defsystem "eikonal.harness.native.storage"
  :description "The storage hub as a native service"
  :long-description
  "P3's first service row.  The hub keeps its two pieces of state and its four
generic methods; it is a plain CLOS class outside the framework, registered under
the consumer-visible `storage' symbol by the adapter's provide mapping."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.service"
               "alexandria"
               "eikonal.harness.native.config"
               "cosmokit"
               "eikonal.harness.util.json"
               "eikonal.harness.util.workspace-path"
               "uiop"
               "eikonal.harness.util.closed-set")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "storage-protocol-package")
                             (:file "storage-protocol-errors")
                             (:file "storage-protocol-backend")
                             (:file "storage-protocol-registry")
                             (:file "storage-protocol-index")
                             (:file "storage-package")
                             (:file "storage-index")
                             (:file "storage-domain-package")
                             (:file "storage-domain-errors")
                             (:file "storage-domain-spec")
                             (:file "storage-domain-events")
                             (:file "storage-domain-domain")
                             (:file "storage-domain-index")
                             (:file "storage-json-package")
                             (:file "storage-json-errors")
                             (:file "storage-json-fs")
                             (:file "storage-json-atomic")
                             (:file "storage-json-format")
                             (:file "storage-json-single-unit")
                             (:file "storage-json-per-record-unit")
                             (:file "storage-json-index")
                             (:file "session-query-sqlite-package")
                             (:file "session-query-sqlite-query")
                             (:file "session-query-sqlite-where")
                             (:file "session-query-sqlite-snippet"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.storage/tests"))))

(defsystem "eikonal.harness.native.storage/tests"
  :description "FiveAM suite for the native storage hub"
  :depends-on ("eikonal.harness.native.storage"

               "eikonal.harness.util.test-support"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.storage/tests '#:run-tests)))

;;;; RH2.6: session-query-sqlite tests; the package lives in native/storage/src, so this suite is a
;;;; secondary system of eikonal.harness.native.storage.
(defsystem "eikonal.harness.native.storage/session-query-sqlite/tests"
  :description "FiveAM suite for the native SQLite index query rules"
  :depends-on ("eikonal.harness.native.storage"
               "fiveam"
               "eikonal.harness.util.test-support")
  :serial t
  :components ((:module "tests"
                :components ((:module "session-query-sqlite"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "where")
                                           (:file "snippet")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.session-query-sqlite/tests
 '#:run-tests)))

;;;; RH2.6: storage-json tests; the package lives in native/storage/src, so this suite is a
;;;; secondary system of eikonal.harness.native.storage.
(defsystem "eikonal.harness.native.storage/storage-json/tests"
  :description "FiveAM suite for the native JSON storage backend"
  :depends-on ("eikonal.harness.native.storage"
               "eikonal.harness.native.storage"

               "eikonal.harness.native.storage"
               "eikonal.harness.util.json"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "storage-json"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "contract")
                                           (:file "json-backend")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.storage-json/tests '#:run-tests)))

;;;; RH2.6: storage-protocol tests; the package lives in native/storage/src, so this suite is a
;;;; secondary system of eikonal.harness.native.storage.
(defsystem "eikonal.harness.native.storage/storage-protocol/tests"
  :description "FiveAM suite for the native storage hub protocol"
  :depends-on ("eikonal.harness.native.storage"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "storage-protocol"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "registry")
                                           (:file "service")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.storage-protocol/tests
 '#:run-tests)))

;;;; RH2.6: storage-domain tests; the package lives in native/storage/src, so this suite is a
;;;; secondary system of eikonal.harness.native.storage.
(defsystem "eikonal.harness.native.storage/storage-domain/tests"
  :description "FiveAM test suite for the native storage domain"
  :depends-on ("eikonal.harness.native.storage"

               "eikonal.harness.native.storage"
               "eikonal.harness.native.storage"
               "eikonal.harness.native.storage"
               "eikonal.harness.util.json"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.config"
               "eikonal.harness.native.host"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :components ((:module "storage-domain"
                              :serial t
                              :components (
                                           (:file "package")
                                           (:file "suite")
                                           (:file "memory-backend")
                                           (:file "domain")
                                           )))))
  :perform (test-op (operation component)
             (declare (ignore operation component))
             (symbol-call '#:eikonal.harness.native.storage-domain/tests '#:run-tests)))
