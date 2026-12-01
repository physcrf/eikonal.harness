(defsystem "eikonal.harness.settings.settings"
  :description "Common Lisp port of the harness user-settings seam"
  :long-description
  "Port of @deepseek-ai/dsh-settings from TypeScript to Common Lisp.

The service definition for the user-settings capability seam.  A provider stores
one raw document of per-namespace sections; a plugin registers a namespace
schema and reads the resolved value, which layers schema defaults, the
registrant's composition base, and the user document section, in that order.

The base class owns namespace registration, resolution, validation, change
detection, and the two commit events.  A provider implements raw-document storage
and calls SETTINGS-PUBLISH when storage changed underneath it.  Writes are
serialized per namespace and refused when the namespace moved since the caller
read it, and a path-addressed write exists so an editor holding a redacted view
cannot delete a secret it never received.

Four parts of the original are not ported.  The `Remote` read-half views belong to
the unported api layer, and `dsh-invariants` is recorded as not ported, so the
INVARIANT rethrow in the listener fan-out has no producer.  There is no
asynchrony, which removes the per-namespace write queue and the watcher
serialization with it.  And `deepFreeze` has no counterpart, which
EIKONAL.HARNESS.UTIL.VALUES already records.  See src/index.lisp for the rest."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "cordis" "schemastery" "eikonal.harness.settings.config" "eikonal.harness.util.values" "eikonal.harness.util.json" "cl-ppcre"
               "eikonal.harness.util.atomic-write" "eikonal.harness.util.home-paths")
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
  :in-order-to ((test-op (test-op "eikonal.harness.settings.settings/tests"))))

(defsystem "eikonal.harness.settings.settings/tests"
  :description "FiveAM test suite for the harness settings seam Common Lisp port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.settings.settings" "fiveam")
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
             (symbol-call '#:eikonal.harness.settings.settings/tests '#:run-tests)))
