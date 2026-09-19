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
  :depends-on ("alexandria" "serapeum" "cl-ppcre" "trivia")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "utils")
                             (:file "fiber")
                             (:file "context")
                             (:file "reflect")
                             (:file "events")
                             (:file "logger")
                             (:file "service")
                             (:file "registry"))))
  :in-order-to ((test-op (test-op "cordis/tests"))))

(defsystem "cordis/tests"
  :description "FiveAM test suite for the Cordis Common Lisp port"
  :depends-on ("cordis" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "utils")
                             (:file "context")
                             (:file "reflect")
                             (:file "fiber")
                             (:file "effect")
                             (:file "events")
                             (:file "registry")
                             (:file "service")
                             (:file "logger"))))
  :perform (test-op (operation component)
             (symbol-call '#:cordis/tests '#:run-tests)))