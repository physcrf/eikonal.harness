;;;; error-projection.sexp --- error families and how they reach a caller
;;;;
;;;; Read by tools/check-error-projection.py.  A family is one base condition and
;;;; every condition that inherits it (directly or transitively).  ROOT is the
;;;; direct superclass the base must keep; INFO says whether %ERROR-INFO in
;;;; core/tools projects a (:NAME :CODE) plist for the family.  A family with
;;;; INFO "no" is a refusal family that deliberately stays outside HARNESS.ERROR:
;;;; upstream's errorInfo answered undefined for a plain Error, and adding :info
;;;; would change the durable tool-result shape.
;;;;
;;;; The table is a protocol record, not a migration target: see
;;;; docs/error-projection.md and docs/lispification-status.md §10.3.

(:FAMILIES
 ((:NAME "harness.error"
   :ROOT "harness.error"
   :INFO "yes"
   :OUTCOME "tool-result :error / outcome")
  (:NAME "tools-error"
   :ROOT "error"
   :INFO "no"
   :OUTCOME "tool-result without :info")
  (:NAME "settings-error"
   :ROOT "error"
   :INFO "no"
   :OUTCOME "in-image config refusal")
  (:NAME "defconfig-error"
   :ROOT "error"
   :INFO "no"
   :OUTCOME "definition-time (macroexpansion)")
  (:NAME "plan-mode-error"
   :ROOT "error"
   :INFO "no"
   :OUTCOME "tool-result without :info")
  (:NAME "repeat-tool-reminder-error"
   :ROOT "error"
   :INFO "no"
   :OUTCOME "tool-result without :info")
  (:NAME "jobs-local-error"
   :ROOT "error"
   :INFO "no"
   :OUTCOME "tool-result without :info")
  (:NAME "job-registry-error"
   :ROOT "error"
   :INFO "no"
   :OUTCOME "tool-result without :info")))
