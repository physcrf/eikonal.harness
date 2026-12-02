(defsystem "eikonal.harness.native.telemetry-otel"
  :description "Native port of the OTel telemetry decisions"
  :long-description
  "P3 migration of telemetry/otel.  The package is renamed to
eikonal.harness.native.telemetry-otel and the legacy system is retired; the decision surface and
its checks are unchanged.  The ported sources had no plugin tail, so no
service class or context lookup is introduced.

Port of @deepseek-ai/dsh-otel's decision half: the resolved OTLP/HTTP log transport
settings and the ordinary event record shape.

Not ported: the OTel SDK integration, the batch processors, and the HTTP exporter.

Components load in the order PACKAGE, TRANSPORT, EVENTS."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("alexandria" "uiop")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "transport")
                             (:file "events"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.telemetry-otel/tests"))))

(defsystem "eikonal.harness.native.telemetry-otel/tests"
  :description "FiveAM test suite for the OTel decision port"
  :depends-on ("eikonal.harness.util.test-support"
               "eikonal.harness.native.telemetry-otel" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.telemetry-otel/tests '#:run-tests)))
