(defsystem "dsh.experimental.claude-code-mods"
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
  :depends-on ("dsh.util.json" "dsh.util.timeout" "dsh.util.crypto" "dsh.util.http"
               "dsh.core.tools" "dsh.core.scope" "dsh.llm.llm" "dsh.interaction.commands"
               "dsh.subprocess.subprocess" "dsh.core.agent" "dsh.core.session"
               "dsh.fs.fs"
               "dsh.storage.storage-domain" "schemastery"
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
  :in-order-to ((test-op (test-op "dsh.experimental.claude-code-mods/tests"))))

(defsystem "dsh.experimental.claude-code-mods/tests"
  :description "FiveAM test suite for the claude-code-mods pure modules"
  :depends-on ("dsh.experimental.claude-code-mods" "dsh.core.session" "dsh.core.agent"
               "dsh.storage.storage" "dsh.storage.storage-json" "dsh.storage.storage-domain"
               "dsh.fs.fs" "dsh.fs.fs-local" "dsh.subprocess.subprocess"
               "dsh.util.json" "dsh.util.timeout"
               "cordis" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:dsh.experimental.claude-code-mods/tests '#:run-tests)))
