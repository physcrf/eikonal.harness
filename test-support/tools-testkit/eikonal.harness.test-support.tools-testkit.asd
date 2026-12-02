(defsystem "eikonal.harness.test-support.tools-testkit"
  :description "Mount helper for the native tool registry"
  :long-description
  "A suite that used to load the `tool-runtime' Cordis plugin mounts the native
TOOL-RUNTIME-SERVICE through the compat adapter instead, provided under the
consumer-visible +TOOL-RUNTIME-SERVICE-NAME+ key.  The helper is shared by the
consumer suites whose fixtures used to mount the legacy plugin by name, so the
wiring of the registry's constructor arguments and its provide mapping lives in
one place.

The registry takes its prompt registry and its four optional capability seams as
constructor arguments; the helper resolves the former from the surrounding tree
and forwards the latter, defaulting each to NIL — the documented degrade for a
deployment that mounts none of them.

The key, the registry vocabulary, and the error family are the native package's
own, because the native port is the only tool layer the tree mounts."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis"
               "eikonal.harness.native.service"
               "eikonal.harness.native.compat"
               "eikonal.harness.native.tools"
               "eikonal.harness.native.system-prompt")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "index")))))
