(defsystem "eikonal.harness.settings.config"
  :description "DEFCONFIG resolved-view macro, independent of the settings service"
  :long-description
  "The DEFCONFIG macro: a slot table expands to a resolved config view class,
its predicate and constructor, and optionally a schemastery schema built from
the same table.

It lives in its own leaf system rather than inside
EIKONAL.HARNESS.SETTINGS.SETTINGS so a leaf service can use config views without
depending on the settings service, its provider, or its file layer.  The macro
reads a wire plist through EIKONAL.HARNESS.UTIL.JSON's JSON-OBJECT-FIELD and
builds schemas with SCHEMASTERY; it authors no runtime behavior of its own.

EIKONAL.HARNESS.SETTINGS.SETTINGS re-exports DEFCONFIG, so the historical
import from that package keeps working."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("schemastery" "eikonal.harness.util.json")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "defconfig")))))
