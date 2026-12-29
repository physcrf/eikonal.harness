(defsystem "eikonal.harness.native.metrics"
  :description "Derived session metrics and a pluggable metrics sink"
  :long-description
  "Fold the durable session events into small derived metric records and hand
them to a caller-supplied sink.

The sink is a function of one plist, matching the host logger's sink shape.  A
record names only derived fields: session id, turn/step, tool name and call id,
duration from the `tool/call' row to its `tool/result' row, the error bit and
failure code/name, token counts and the provider/model, or a closed turn's reason
kind.  It never carries tool arguments, tool output, message text, or a system
prompt, so a sink cannot leak credentials through a metric.

The durations are the durable row times, not the tool body's own execution time;
a parallel group's call rows are appended before their bodies start and its
result rows commit in model order, so the derived duration is an upper bound
that also covers scheduling and head-of-line waits.

ATTACH-SESSION-METRICS registers the collector on a host context's `session/event'
feed as a global listener and answers its disposer; SESSION-METRICS-OBSERVE folds
one event by hand for a caller that already has the feed."
  :version "1.0.0"
  :license "MIT"
  :depends-on ("eikonal.harness.native.host"
               "eikonal.harness.native.session"
               "eikonal.harness.native.llm")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "metrics"))))
  :in-order-to ((test-op (test-op "eikonal.harness.native.metrics/tests"))))

(defsystem "eikonal.harness.native.metrics/tests"
  :description "FiveAM suite for the derived session metrics"
  :depends-on ("eikonal.harness.native.metrics"
               "eikonal.harness.util.test-support"
               "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.native.metrics/tests '#:run-tests)))
