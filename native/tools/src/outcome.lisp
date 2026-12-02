;;;; outcome.lisp --- the cross-boundary outcome projection of one tool result
;;;;
;;;; The wire shape TOOL-RESULT-TO-PLIST answers is what the durable log and the
;;;; model see.  This is the other codec docs/condition-outcome.md §6 names: the
;;;; same result read as a status/code/recoveries value a host surface can route
;;;; on without parsing a message.

(in-package #:eikonal.harness.native.tools)

(defun %tool-outcome-code (result)
  "The routable code of RESULT's failure, or UNKNOWN.

A harness error records `:code' beside its message; an abort records it under
`:info'.  Both are the wire spellings this port already writes."
  (let ((error (tool-result-error result)))
    (or (and error (getf error :code))
        (and error (getf (getf error :info) :code))
        "UNKNOWN")))

(defun tool-outcome (result &key cancelled (recoveries nil) (undo-group nil))
  "Project RESULT into the outcome shape of docs/condition-outcome.md §6.

RESULT is a TOOL-RESULT or its wire plist.  CANCELLED wins over IS-ERROR, which is
the original's explicit ordering: a cancelled call that also produced content is
still cancelled.  RECOVERIES and UNDO-GROUP come from the surface that observed
the failure; this codec does not invent them."
  (let ((result (tool-result-from-plist result)))
    (cond
      (cancelled
       (list :status :cancelled
             :code "ABORTED"
             :message "tool call cancelled"
             :recoveries recoveries
             :undo-group undo-group))
      ((tool-result-is-error-p result)
       (list :status :failed
             :code (%tool-outcome-code result)
             :message (or (getf (tool-result-error result) :message)
                          "tool call failed")
             :recoveries recoveries
             :undo-group undo-group))
      (t
       (list :status :ok
             :value (if (tool-result-value-present-p result)
                        (tool-result-value result)
                        (tool-result-content result))
             :recoveries recoveries
             :undo-group undo-group)))))
