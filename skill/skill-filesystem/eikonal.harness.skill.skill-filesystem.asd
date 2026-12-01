(defsystem "eikonal.harness.skill.skill-filesystem"
  :description "Common Lisp port of the harness local filesystem skill provider"
  :long-description
  "Port of @deepseek-ai/dsh-skill-filesystem from TypeScript to Common Lisp.

One implementation of the `ctx.skills' provider registry: it discovers
directory-bundle and flat Markdown skills from project, custom, and user roots,
parses YAML frontmatter, and loads bodies through `ctx.fs' when a filesystem
service is present.  `src/index.ts' is the original's whole runtime content.

Two parts of the original have no counterpart here and are recorded in
src/index.lisp: the Chokidar/file-watch manager (this port has no file watcher,
as util/home-paths and settings-file also record) and the `yaml' dependency,
whose frontmatter subset src/yaml.lisp re-implements."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria"
               "cordis"
               "cl-ppcre"
               "schemastery"
               "sb-posix"
               "eikonal.harness.skill.skill"
               "eikonal.harness.fs.fs"
               "eikonal.harness.fs.fs-local"
               "eikonal.harness.llm.llm"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.util.timeout")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "errors")
                             (:file "yaml")
                             (:file "index"))))
  :in-order-to ((test-op (test-op "eikonal.harness.skill.skill-filesystem/tests"))))

(defsystem "eikonal.harness.skill.skill-filesystem/tests"
  :description "FiveAM test suite for the local filesystem skill provider port"
  :depends-on ("eikonal.harness.skill.skill-filesystem"
               "eikonal.harness.skill.skill"
               "eikonal.harness.fs.fs"
               "eikonal.harness.fs.fs-local"
               "eikonal.harness.util.home-paths"
               "eikonal.harness.util.timeout"
               "cordis"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "yaml")
                             (:file "discovery"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.skill.skill-filesystem/tests '#:run-tests)))
