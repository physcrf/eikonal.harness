(defsystem "eikonal.harness.native.settings"
  :description "The user-settings seam as a native service"
  :long-description
  "P3 migration of settings/settings.  The namespace grammar, the object model,
the document codec, the schema projections, the secret redaction, the registration
table, the revision tracking, the write paths, and the two commit events are
unchanged.  The plugin tail becomes SETTINGS-SERVICE, a plain
EIKONAL.HARNESS.NATIVE.SERVICE service that does NOT inherit `cordis:service':
the registration context and, for the file-backed provider, the row's
configuration are constructor arguments, so no body resolves a service through
`cordis:context-get'.  ACTIVATE records the write-refusal teardown before loading
and publishing the provider's document and stores every disposer; DEACTIVATE runs
them in reverse.  The `settings/updated' and `settings/document-updated'
notifications still dispatch through the host's Cordis event bus, because that is
where consumers register their observers.

The legacy package stays loaded: the native package imports and re-exports its
`settings' symbol so the tree's `:provide' alist maps the native service onto the
one key consumers already resolve.  The provider protocol keeps its names and
shapes, and INDEX.LISP bridges all five hooks, the four internal accessors, and
SERVICE-CTX in both directions, so a native consumer can hold the legacy provider
the tree still provides and a legacy caller can hold a native one.  The bridge
goes away with the legacy package.

The components load in the order PACKAGE, ERRORS, TYPES, OBJECT, REDACT, SCHEMA,
LEGACY, FILE-LAYER, INDEX, PROVIDER."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "cl-ppcre"
               "schemastery"
               "eikonal.harness.native.service"
               "eikonal.harness.settings.settings"
               "eikonal.harness.settings.config"
               "eikonal.harness.util.values"
               "eikonal.harness.util.json"
               "eikonal.harness.util.atomic-write"
               "eikonal.harness.util.home-paths")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "types")
                             (:file "object")
                             (:file "redact")
                             (:file "schema")
                             (:file "legacy")
                             (:file "file-layer")
                             (:file "index")
                             (:file "provider"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.settings/tests"))))

(defsystem "eikonal.harness.native.settings/tests"
  :description "FiveAM suite for the native user-settings seam"
  :depends-on ("eikonal.harness.native.settings"
               "eikonal.harness.native.compat"
               "eikonal.harness.test-support.settings-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.util.json"
               "eikonal.harness.util.atomic-write"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "memory")
                             (:file "settings")
                             (:file "mutate")
                             (:file "schema")
                             (:file "defconfig")
                             (:file "provider-file"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.settings/tests '#:run-tests)))
