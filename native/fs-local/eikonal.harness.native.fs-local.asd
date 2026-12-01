(defsystem "eikonal.harness.native.fs-local"
  :description "The host-filesystem backend as a native service"
  :long-description
  "P3 migration of fs/fs-local.  The provider behavior is unchanged: realpath-
derived target identity makes aliases share stale guards, a write through a
symlink updates its target without replacing the link, atomically published
overwrites are guarded by version intents, and a listing is READDIR rather than
DIRECTORY.  The three mechanisms this port spells differently from the original —
a second-resolution version token, a hand-encoded `file:` URI, and no Windows
branch — are the source file headers' story, unchanged here.

The plugin tail becomes LOCAL-FILE-SYSTEM, a plain native service class (a CLOS
subclass of the seam's FILE-SYSTEM, hence of NATIVE.SERVICE — not a
`cordis:service') that implements the seam's primitives.  Subclassing the seam
rather than composing it is what keeps the base methods and the legacy-generic
bridge that EIKONAL.HARNESS.NATIVE.FS already specializes on that class.  The row's
configuration is a constructor argument (`:CONFIGURATION', with `:CONFIG' accepted
so the tree's hosted rule needs only the class and package renamed);
INITIALIZE-INSTANCE runs VALIDATE-CONFIG once and the entry points read the
resolved plist from the service's own slot.  No body resolves a service or a
configuration through `cordis:context-get'.  The composition provides the instance
under EIKONAL.HARNESS.NATIVE.FS:+FS-SERVICE-NAME+ through the compat adapter's
`:provide' alist, which is what makes one implementation per context a property of
the tree's provide step.

EIKONAL.HARNESS.NATIVE.FS stays the protocol anchor: it owns the generics, the
typed error, and the closed code set, and its legacy-generic specializations on
the native FILE-SYSTEM class mean a legacy consumer reaches this class's methods
without a second bridge in this system.

The components load in the order PACKAGE, ERRORS, FSIO, INDEX."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "schemastery"
               "eikonal.harness.native.service"
               "eikonal.harness.native.fs"
               "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.util.atomic-write"
               "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "fsio")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.fs-local/tests"))))

(defsystem "eikonal.harness.native.fs-local/tests"
  :description "FiveAM test suite for the native host-filesystem backend"
  :depends-on ("eikonal.harness.native.fs-local"
               "eikonal.harness.native.fs"
               "eikonal.harness.fs.fs"
               "eikonal.harness.native.compat"
               "eikonal.harness.test-support.fs-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.native.llm"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "fsio")
                             (:file "filesystem"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.fs-local/tests '#:run-tests)))
