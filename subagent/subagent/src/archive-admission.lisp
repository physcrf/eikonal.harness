;;;; archive-admission.lisp --- which subagent descendants an archived Session still owns
;;;;
;;;; Port of `packages/subagent/subagent/src/archive-admission.ts' minus the
;;;; Workspace registry listeners: the durable-lineage walk that answers "which
;;;; running subagent descendants does this Session still have inside a turn",
;;;; and the activity item each one reports.
;;;;
;;;; The lineage is read as data: a child whose header names its parent AND
;;;; carries the subagent origin this package records.  A fork shares the lineage
;;;; field without the origin and is an independent conversation, so it never
;;;; holds its source.  Because the chain is data, a damaged header that loops is
;;;; visited once rather than followed forever.
;;;;
;;;; Differences from the original:
;;;;   The listeners are not installed
;;;;     `workspace/session-activity' and `workspace/session-stop' belong to the
;;;;     Workspace registry, which this port has not ported.  What is here is the
;;;;     pair they call: RUNNING-SUBAGENT-DESCENDANTS and the activity items.
;;;;   The label is a caller-supplied reader
;;;;     The original reads the durable descriptor through a live Session
;;;;     observation.  SUBAGENT-ACTIVITY-ITEMS takes LABEL-OF, so a caller with
;;;;     that reader passes it and a caller without one gets the id alone — the
;;;;     same degradation, without this module needing the query service.

(in-package #:eikonal.harness.subagent.subagent)

(defun %subagent-child-p (agent)
  "Whether AGENT is a delegated child rather than an independent conversation."
  (let ((header (session-header (agent-session agent))))
    (and (session-header-parent-session header)
         (eq (session-header-origin header) :subagent))))

(defun running-subagent-descendants (agents root-id)
  "The running subagent descendants of ROOT-ID, at any depth, in breadth-first order.

AGENTS is every live agent.  A descendant joins the answer only while its status
is `:running'; its own children are still visited, so a stopped child cannot hide
a running grandchild.  A lineage loop is followed once."
  (let ((children (make-hash-table :test #'equal))
        (running '())
        (pending (list root-id))
        (seen (make-hash-table :test #'equal)))
    (dolist (agent agents)
      (when (%subagent-child-p agent)
        (let ((parent (session-header-parent-session (session-header (agent-session agent)))))
          ;; Appended, so siblings keep the registry's order and the walk is
          ;; breadth-first in that order.
          (setf (gethash parent children)
                (nconc (gethash parent children) (list agent))))))
    ;; The asked Session is marked before the walk, so a damaged chain that names
    ;; it from below is visited once and never reported as its own descendant.
    (setf (gethash root-id seen) t)
    (loop while pending
          do (let ((parent-id (pop pending)))
               (dolist (child (gethash parent-id children))
                 (let ((id (agent-id child)))
                   (unless (gethash id seen)
                     (setf (gethash id seen) t)
                     (when (eq (agent-status child) :running)
                       (push child running))
                     (setf pending (nconc pending (list id))))))))
    (nreverse running)))

(defun subagent-activity-items (agents root-id &optional label-of)
  "The activity items for ROOT-ID's running subagent descendants.

LABEL-OF, when supplied, is a function of one agent answering its durable
creation label or NIL.  A label reader that signals names the child by id alone:
a damaged descriptor is data damage in the child, and the report still names it."
  (mapcar (lambda (child)
            (let ((label (when label-of
                           (handler-case (funcall label-of child)
                             (error () nil)))))
              (if label
                  (list :id (agent-id child) :label label)
                  (list :id (agent-id child)))))
          (running-subagent-descendants agents root-id)))
