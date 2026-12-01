(defsystem "eikonal.harness.schedule.schedule"
  :description "Common Lisp port of the Schedule input validation"
  :long-description
  "Port of @deepseek-ai/dsh-schedule's input half from TypeScript to Common Lisp.

INPUT.LISP is the error taxonomy, the title rule, the time-zone selector, an
explicit-offset instant, and a local `at' resolved through UTC or a fixed offset.

The durable fold (creates, deletes, dispatches, and id allocation) is FOLD.LISP.
DECODE.LISP validates the durable records and changes (the version-1 shapes).
WALL.LISP resolves the daily and weekly rules in a fixed-offset zone.
CRON.LISP is the five-field dialect: expansion, Sunday folding, and canonical spelling.
CRON.LISP is the dialect and its date search; DELIVERY.LISP the retained delivery history
and the durable task.
UPDATE.LISP resolves a name, instruction, or timing update against the retained record;
VIEW.LISP is the model-facing view and the reminder framing.
RUNTIME.LISP is the decision half of the runtime: due tasks, delivery groups, commits,
and the next timer delay.  SERVICE.LISP is the request handling that needs no storage:
the history bound, the list ordering, and the task binding.  The timer, the storage
tables, and the Session I/O are the caller's.  An IANA zone is validated by shape but not resolved,
because this port carries no IANA database.  See log.md.

Components load in the order PACKAGE, INPUT, FOLD, DECODE, WALL, CRON, DELIVERY, UPDATE, VIEW, RUNTIME, SERVICE."
  :version "0.1.0"
  :license "MIT"
  :depends-on ("cl-ppcre" "uiop" "eikonal.harness.util.values" "eikonal.harness.util.json"
               "eikonal.harness.util.time")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "package")
                             (:file "input")
                             (:file "fold")
                             (:file "decode")
                             (:file "wall")
                             (:file "rrule")
                             (:file "timing")
                             (:file "host-task")
                             (:file "host-service")
                             (:file "file-store")
                             (:file "cron")
                             (:file "delivery")
                             (:file "update")
                             (:file "view")
                             (:file "runtime")
                             (:file "service")
                             (:file "driver"))))
  :in-order-to ((test-op (test-op "eikonal.harness.schedule.schedule/tests"))))

(defsystem "eikonal.harness.schedule.schedule/tests"
  :description "FiveAM test suite for the Schedule input port"
  :depends-on ("alexandria"
               "eikonal.harness.util.test-support"
               "eikonal.harness.schedule.schedule" "fiveam")
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "package")
                             (:file "suite")
                             (:file "fold")
                             (:file "decode")
                             (:file "wall")
                             (:file "rrule")
                             (:file "timing")
                             (:file "host-task")
                             (:file "host-service")
                             (:file "file-store")
                             (:file "cron")
                             (:file "delivery")
                             (:file "update")
                             (:file "view")
                             (:file "runtime")
                             (:file "service")
                             (:file "driver")
                             (:file "framing")
                             (:file "deliver"))))
  :perform (test-op (operation component)
             (symbol-call '#:eikonal.harness.schedule.schedule/tests '#:run-tests)))
