(defsystem "cordis-logger-console"
  :description "Common Lisp port of the cordis console logger exporter"
  :long-description
  "Port of @deepseek-ai/cordis-plugin-logger-console from TypeScript to Common
Lisp: one line per log message, carrying a timestamp, the message's level tag,
the logger name in a name-derived colour, and an indented body.

Two parts of the original have no counterpart here:

  index.ts
    The Node entry.  It overrides the `%o` and `%O` placeholders with
    `util.inspect`, and takes its colour default from `supports-color`, which
    asks the terminal.  FORMAT-LOG here already prints a value with
    PRINC-TO-STRING, and nothing in this port inspects a terminal, so the base
    class is the whole exporter.

  ConsoleExporter.Config
    The schemastery schema.  It is what the loader validates the config against
    and where two of the defaults come from; no ported plugin declares one yet,
    so the defaults are supplied in code and the config is read field by field.

The exporter is a class upstream and a structure here, because this port's
EXPORTER is a struct carrying an EXPORT-FN.  The timestamp the next message's
delta is measured from therefore lives in that closure rather than on an object."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cordis" "cosmokit")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "logger-console"))))
  :in-order-to ((test-op (test-op "cordis-logger-console/tests"))))

(defsystem "cordis-logger-console/tests"
  :description "FiveAM test suite for the console logger exporter port"
  :depends-on ("cordis-logger-console" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "logger-console"))))
  :perform (test-op (operation component)
             (symbol-call '#:cordis-logger-console/tests '#:run-tests)))
