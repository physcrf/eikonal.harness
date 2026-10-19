;;;; internal.lisp --- the adjacent-Agent messaging tool marker and the vocabulary ledger
;;;;
;;;; Differences from the original:
;;;;
;;;;   The marker is asserted through object identity
;;;;     `Object.defineProperty' installs a non-enumerable, symbol-keyed property,
;;;;     so the original's cases assert that the property is invisible to the
;;;;     definition's own members and that an unmarked or copied definition is
;;;;     refused.  The port carries the mark in an EQ table keyed by the definition
;;;;     object, so the same three properties are asserted directly: the answered
;;;;     object is the given object, its members did not change, and an EQUAL copy
;;;;     is not marked.
;;;;   The vocabulary is asserted through export status and membership
;;;;     The original's vocabularies are types, so no runtime case can observe
;;;;     them.  Here they are constants, so the suite pins which of them are
;;;;     external and that each still spells every activity, kind, reason, and code
;;;;     the surface answers.

(in-package #:eikonal.harness.subagent.subagent/tests)

(in-suite subagent-suite)

(defun %external-symbol-p (name)
  "Whether NAME names an external symbol of the package under test."
  (eq :external (nth-value 1 (find-symbol name '#:eikonal.harness.subagent.subagent))))

(test adjacent-send-message-tool-marking
  "The mark follows object identity: it answers the given object, leaves that
object's own members untouched, and is not inherited by an EQUAL copy."
  (let* ((definition (list :name "send_message"
                           :description "Send a message to an adjacent agent."
                           :parameters (list :type :object :properties (list))))
         (members (copy-list definition))
         (copy (copy-list definition))
         (marked (mark-adjacent-agent-send-message-tool definition)))
    (is (eq definition marked)
        "MARK answers the very definition it was given")
    (is (equal members definition)
        "the definition's own members are untouched, so the mark is not enumerable")
    (is (is-adjacent-agent-send-message-tool definition)
        "every holder of the marked object sees the mark")
    (is (is-adjacent-agent-send-message-tool marked))
    (is (not (is-adjacent-agent-send-message-tool copy))
        "an EQUAL copy carries no mark, as a copy inherits no property definition")
    (is (not (is-adjacent-agent-send-message-tool nil))
        "NIL is never the standard adjacent-Agent messaging tool")
    (is (not (is-adjacent-agent-send-message-tool (list :name "send_message")))
        "a definition that was never marked is not the standard tool")))

(test adjacent-send-message-tool-marking-repeats
  "Marking an already marked definition answers that object again with the same
verdict, so a repeated composition is harmless."
  (let* ((definition (list :name "send_message"))
         (once (mark-adjacent-agent-send-message-tool definition))
         (twice (mark-adjacent-agent-send-message-tool once)))
    (is (eq definition twice))
    (is (is-adjacent-agent-send-message-tool twice))))

(test control-vocabulary-export-status
  "The vocabularies whose type-level counterparts the original exports are
external; the gateway codes, owned by the Remote gateway protocol, are not."
  (is (%external-symbol-p "+SUBAGENT-LIST-ENTRY-KINDS+"))
  (is (%external-symbol-p "+SUBAGENT-LIST-ENTRY-REASONS+"))
  (is (%external-symbol-p "+SUBAGENT-LIST-ENTRY-ACTIVITIES+"))
  (is (%external-symbol-p "+SUBAGENT-CONTROL-ERROR-CODES+"))
  (is (not (%external-symbol-p "+SUBAGENT-CONTROL-GATEWAY-CODES+"))
      "the gateway vocabulary belongs to the gateway protocol, not to this module"))

(test control-vocabulary-covers-the-surface
  "Each ledger still spells every kind, reason, activity, and code the surface
answers with, so a drifted vocabulary fails here rather than going stale."
  (is (equal '(:child :diagnostic) +subagent-list-entry-kinds+))
  (is (equal '(:corrupt :unsupported :unavailable) +subagent-list-entry-reasons+))
  (is (equal '(:running :inactive) +subagent-list-entry-activities+))
  (dolist (code '("subagent/invalid-time-zone"
                  "subagent/parent-unavailable"
                  "subagent/not-resumable"
                  "subagent/unauthorized"
                  "subagent/attachment-invalid"
                  "subagent/delivery-unavailable"
                  "subagent/projections-unavailable"))
    (is (member code +subagent-control-error-codes+ :test #'equal)
        (format nil "the wire ledger names ~a" code)))
  (dolist (code '(:bad-request :cancelled :internal))
    (is (member code eikonal.harness.subagent.subagent::+subagent-control-gateway-codes+)
        (format nil "the internal gateway ledger names ~a" code))))
