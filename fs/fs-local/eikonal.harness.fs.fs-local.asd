(defsystem "eikonal.harness.fs.fs-local"
  :description "Common Lisp port of the harness host-filesystem backend"
  :long-description
  "Port of @deepseek-ai/dsh-fs-local from TypeScript to Common Lisp.

The host-filesystem implementation of the `fs` service.  Realpath-derived target
identity makes aliases share stale guards, and a write through a symlink updates
its target without replacing the link.  FSIO.LISP is the Cordis-free mechanics —
path resolution, metadata probes, listings, strict UTF-8 reads, atomic
publication, and literal editing — and INDEX.LISP is the service that exposes
them.

Three mechanisms the original takes from its platform are different here.  The
version token is second-resolution, because this SBCL build reports whole seconds
and no nanosecond accessor exists; a directory listing is `readdir', because
DIRECTORY cannot stand in for it — with symlink resolution a link collapses into
its target, and without it every entry SBCL cannot stat is dropped, which is
exactly a dangling symbolic link; and a `file:` URI is encoded by
hand, since `pathToFileURL` is a platform function.  The Windows branch — DACL
copying and `ReplaceFileW` through koffi FFI — is not ported, and the
per-targetKey promise lock is gone with the asynchrony it existed for.  See the
source file headers for each."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis" "schemastery" "eikonal.harness.fs.fs" "eikonal.harness.util.timeout"
               "eikonal.harness.util.crypto" "eikonal.harness.util.home-paths" "eikonal.harness.util.atomic-write")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "fsio")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.fs.fs-local/tests"))))

(defsystem "eikonal.harness.fs.fs-local/tests"
  :description "FiveAM test suite for the harness local filesystem backend"
  :depends-on ("eikonal.harness.fs.fs-local" "eikonal.harness.fs.fs" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "fsio")
                             (:file "filesystem"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.fs.fs-local/tests '#:run-tests)))
