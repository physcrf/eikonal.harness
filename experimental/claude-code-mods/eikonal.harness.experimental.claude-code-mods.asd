(defsystem "eikonal.harness.experimental.claude-code-mods"
  :description "Common Lisp port of the Claude Code mods runtime (names, matchers, values)"
  :long-description
  "Port of @deepseek-ai/dsh-claude-code-mods from TypeScript to Common Lisp.

Three pure modules are ported: TOOL-NAMES.LISP (Claude Code tool-name aliases and
the two-way translation, with deployment overrides), MATCHER.LISP (the engine and
mods-API event names, `<namespace>.*' globs, and per-field hook matchers), and
VALUES.LISP (the small value helpers the engine and host share).

Not ported yet: the mod definition/registration surface, the engine, the host
operations, the chain, surfaces, and the testing harness, which together are most
of the package.  See log.md.

MODULE.LISP is the ordered hook registry (`HookRegistry'): adding a mod and its
registrations, removing them, selecting the hooks one event reaches (honoring load
order and the raiser's own order), and reporting the engine events the host never
serves.  DEFINE-MOD.LISP wraps a mod's `register' as a plugin whose mount adds the mod to
the bridge service (CLAUDE-CODE-MODS-ADD) and whose config overlays the mod's
`userConfig'.  CHAIN.LISP is the dispatch chain: one event runs through its matched hooks around
`next', with each hook's own running-time budget and its `.catch' handler.
ENGINE.LISP is the `{ value }'/`{ deny }' op answer, the engine's two refusals, and
the per-session `$.state` store.  Components load in the order PACKAGE, VALUES,
TOOL-NAMES, MATCHER, MODULE, DEFINE-MOD, CHAIN, ENGINE, HOST-OPS, API, ELEMENTS,
SURFACES."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("eikonal.harness.util.json" "eikonal.harness.util.timeout" "eikonal.harness.util.crypto" "eikonal.harness.util.http"
               "eikonal.harness.core.tools" "eikonal.harness.core.scope" "eikonal.harness.llm.llm" "eikonal.harness.interaction.commands"
               "eikonal.harness.subprocess.subprocess" "eikonal.harness.core.agent" "eikonal.harness.core.session"
               "eikonal.harness.fs.fs"
               "eikonal.harness.storage.storage-domain" "schemastery"
               "cl-ppcre" "cordis")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "values")
                             (:file "tool-names")
                             (:file "matcher")
                             (:file "module")
                             (:file "define-mod")
                             (:file "chain")
                             (:file "engine")
                             (:file "engine-run")
                             (:file "host-ops")
                             (:file "host-session")
                             (:file "host-store")
                             (:file "host-fs")
                             (:file "host-http")
                             (:file "host-process")
                             (:file "host-tools")
                             (:file "host-prompt")
                             (:file "host-ui")
                             (:file "timers")
                             (:file "api")
                             (:file "elements")
                             (:file "surfaces")
                             (:file "mount")
                             (:file "testkit")
                             (:file "service")
                             (:file "bridge")
                             (:file "bridge-turn")
                             (:file "bridge-tool"))))
  :in-order-to ((test-op (test-op "eikonal.harness.experimental.claude-code-mods/tests"))))

(defsystem "eikonal.harness.experimental.claude-code-mods/tests"
  :description "FiveAM test suite for the claude-code-mods pure modules"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.experimental.claude-code-mods" "eikonal.harness.core.session" "eikonal.harness.core.agent"
               "eikonal.harness.storage.storage" "eikonal.harness.storage.storage-json" "eikonal.harness.storage.storage-domain"
               "eikonal.harness.fs.fs" "eikonal.harness.fs.fs-local" "eikonal.harness.subprocess.subprocess"
               "eikonal.harness.util.json" "eikonal.harness.util.timeout"
               "cordis" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.experimental.claude-code-mods/tests '#:run-tests)))
