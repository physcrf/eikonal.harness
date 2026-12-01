(defsystem "eikonal.harness.fs.fs-sandbox"
  :description "Common Lisp port of the harness sandbox-enforcing filesystem backend"
  :long-description
  "Port of @deepseek-ai/dsh-fs-sandbox from TypeScript to Common Lisp.

The sandbox-enforcing implementation of the `fs' service.  It extends the local
backend so every text-storage mechanic — resolve, stat, read, list, the atomic
write, and the read-match-write edit — stays the local implementation's, and adds
only the per-call policy fence on the three mutations: `read-only` denies every
mutation, `workspace-write` contains it to the workspace and the platform temp
areas, and `danger-full-access` delegates unfenced.  Reads pass through
untouched.  A denial is the structured FS_SANDBOX_DENIED.

The fence is containment, not a kernel boundary: only the target path is
untrusted, so canonicalize-then-contain answers this surface completely.  The
containment predicate takes the lexical fast path for canonical spellings and
falls back to filesystem identity (device and inode) for alias-equivalent roots.

See src/index.lisp and src/containment.lisp for the deviations, chief among them
the backend being a DEFSERVICE subclassing the ported local backend and the
containment walk using SB-POSIX:STAT where the original uses `node:fs'.
The original's two specs are ported as one suite; the cases that need a scratch
tree outside the automatic temp write grants allocate it exactly as upstream's
helper does, preferring a temp sibling and falling back to the home directory."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "eikonal.harness.fs.fs"
               "eikonal.harness.fs.fs-local"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.sandbox.sandbox-policy")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "containment")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.fs.fs-sandbox/tests"))))

(defsystem "eikonal.harness.fs.fs-sandbox/tests"
  :description "FiveAM test suite for the sandbox-enforcing filesystem backend"
  :depends-on ("eikonal.harness.test-support.session-projection-testkit"
               "eikonal.harness.util.test-support"
               "eikonal.harness.fs.fs-sandbox"
               "cordis"
               "eikonal.harness.fs.fs"
               "eikonal.harness.fs.fs-local"
               "eikonal.harness.sandbox.sandbox"
               "eikonal.harness.sandbox.sandbox-policy"
               "eikonal.harness.native.session-projection"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.fs.fs-sandbox/tests '#:run-tests)))
