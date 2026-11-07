(defsystem "cordis"
  :description "Common Lisp port of the Cordis plugin framework core"
  :long-description
  "Port of the seven core Cordis modules (context, fiber, reflect, events,
service, registry, logger, utils) from TypeScript to Common Lisp.

The port is explicit-functional and synchronous: JS property access through a
Proxy becomes (context-get ctx 'name), and Promise-driven lifecycle transitions
become an explicit driver loop."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "serapeum" "cl-ppcre" "trivia" "closer-mop"
               ;; The wall clock in milliseconds: the original's logger stamps
               ;; `Date.now()', and `GET-UNIVERSAL-TIME' counts whole seconds, so
               ;; every exporter that diffed two stamps read 1000x too small.
               "cosmokit"
               "eikonal.harness.util.threads")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "utils")
                             (:file "fiber")
                             (:file "context")
                             (:file "reflect")
                             (:file "events")
                             ;; SERVICE precedes LOGGER because the logging
                             ;; service specialises SERVICE-RESOLVE-CONFIG,
                             ;; a generic the service file defines.
                             (:file "service")
                             (:file "logger")
                             (:file "registry"))))
  :in-order-to ((test-op (test-op "cordis/tests"))))

(defsystem "cordis/tests"
  :description "FiveAM test suite for the Cordis Common Lisp port"
  ;; SCHEMASTERY is here to exercise the config-validator seam against a real
  ;; implementation; the framework itself takes any function of that shape.
  :depends-on ("cordis" "fiveam" "schemastery")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "utils")
                             (:file "lifecycle")
                             (:file "context")
                             (:file "reflect")
                             (:file "fiber")
                             (:file "effect")
                             (:file "events")
                             (:file "registry")
                             (:file "service")
                             (:file "config")
                             (:file "logger"))))
  :perform (test-op (operation component)
             (symbol-call '#:cordis/tests '#:run-tests)))
