;;;; extension-identities.lisp --- the fixed V3 vocabulary and opaque namespacing
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/extension-identities.ts.
;;;;
;;;; The released V3 reader's first-party event list is a historical snapshot: it
;;;; must not gain entries as the writer's own vocabulary grows.  An ignorable
;;;; event outside it keeps its payload and coordinates but is namespaced, so a
;;;; later build cannot reinterpret it as one of its own kinds.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The list is a keyword set and namespacing is `:PLUGIN:<type>'
;;;;     A decoded event's type is a keyword, so membership is an EQL hash lookup
;;;;     and the namespaced type is the keyword with a PLUGIN: prefix.  The wire
;;;;     spelling appears only in diagnostics.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(defparameter +released-v3-event-types+
  (let ((table (make-hash-table :test #'eq)))
    (dolist (type '(:agent-preset/selected
                    :agent/inbox/spliced
                    :approval/asked
                    :approval/decided
                    :approval/policy
                    :assistant/attempt
                    :assistant/message
                    :command/done
                    :command/run
                    :compaction/end
                    :compaction/prune
                    :compaction/start
                    :compaction/summary
                    :deliverables/presented
                    :feedback/message-delete
                    :feedback/message-put
                    :feedback/record
                    :goal/change
                    :hook/invoked
                    :hook/result
                    :image/offload
                    :llm/retry
                    :llm/retry-started
                    :model/selection
                    :permission/preset
                    :plan/mode
                    :request/context
                    :request/header
                    :sandbox/mode
                    :schedule/change
                    :session-log-deepseek/delivery-accepted
                    :session/end-seed
                    :session/title
                    :session/title-llm-request
                    :step/end
                    :step/start
                    :subagent/catalog
                    :subagent/descriptor
                    :subagent/model-selection-policy
                    :system/message
                    :team/member
                    :team/message/delivered
                    :team/message/queued
                    :team/task
                    :todo/write
                    :tool-workflow/agent-end
                    :tool-workflow/agent-start
                    :tool-workflow/run-end
                    :tool-workflow/run-start
                    :tool/call
                    :tool/ptc-dispatch
                    :tool/ptc-dispatch-start
                    :tool/result
                    :turn/end
                    :turn/start
                    :user/message
                    :web/deepseek-search-llm-request
                    :workspace/changes))
      (setf (gethash type table) t))
    table)
  "First-party event types the released V3 reader understands.

A historical snapshot, independent of the installed writer's own event list: a
type added later is handled by the migration, not silently admitted here.")

(defun namespace-v3-opaque-event (event)
  "Keep an unknown ignorable V3 EVENT opaque after header promotion.

A known event is answered unchanged.  An `ignorable' event whose type is outside
the released list is copied with a namespaced `:TYPE', retaining every coordinate
and the flag."
  (if (and (eq (%field event :ignorable) t)
           (not (gethash (%field event :type) +released-v3-event-types+)))
      (%with-field event :type
                   (intern (string-upcase
                            (format nil "PLUGIN:~a"
                                    (%type-text (%field event :type))))
                           :keyword))
      event))
