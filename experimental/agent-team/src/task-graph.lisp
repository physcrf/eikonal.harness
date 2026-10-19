;;;; task-graph.lisp --- the team's dependency graph
;;;;
;;;; Port of `packages/experimental/agent-team/src/task-graph.ts': the complete
;;;; dependency validation applied after replacing one task snapshot.
;;;;
;;;; Differences from the original:
;;;;   A violation is a keyword
;;;;     `TEAM-TASK-GRAPH-ERROR' carries `:violation' — `:missing', `:duplicate', or
;;;;     `:cycle' — which is the category the Team commands map to their own refusals.
;;;;   Tasks are plists
;;;;     `(:id "task-1" :status :pending|:in_progress|:completed|:deleted
;;;;     :blocked-by (…) …)'; a deleted task is out of the graph.

(in-package #:eikonal.harness.experimental.agent-team)

(define-condition team-task-graph-error (error)
  ((message-text :initarg :message-text :reader team-task-graph-error-message)
   (violation :initarg :violation :reader team-task-graph-error-violation))
  (:report (lambda (condition stream)
             (write-string (team-task-graph-error-message condition) stream))))

(defun %graph-fail (violation format-control &rest arguments)
  (error 'team-task-graph-error
         :violation violation
         :message-text (apply #'format nil format-control arguments)))

(defun %task-in (tasks id)
  (find id tasks :key (lambda (task) (getf task :id)) :test #'equal))

(defun %active-task-p (task)
  (and task (not (eq (getf task :status) :deleted))))

(defun assert-task-graph-candidate (current candidate)
  "Validate the graph of CURRENT tasks with CANDIDATE replacing or joining them.

A blocker must exist and not be deleted, may not be named twice, may not be the task
itself, and the dependency relation may not form a cycle."
  (let ((tasks (append (remove (getf candidate :id) (copy-list current)
                               :key (lambda (task) (getf task :id))
                               :test #'equal)
                       (list candidate))))
    (dolist (task tasks)
      (when (%active-task-p task)
        (let ((seen '()))
          (dolist (blocker (getf task :blocked-by))
            (when (equal blocker (getf task :id))
              (%graph-fail :cycle "team task ~s cannot block itself" (getf task :id)))
            (when (member blocker seen :test #'equal)
              (%graph-fail :duplicate "team task ~s repeats blocker ~s"
                           (getf task :id) blocker))
            (let ((target (%task-in tasks blocker)))
              (unless (%active-task-p target)
                (%graph-fail :missing "blocker task ~s for ~s is missing or deleted"
                             blocker (getf task :id))))
            (push blocker seen)))))
    ;; Depth-first walk: a revisit while still on the stack is a cycle.
    (let ((visiting '())
          (visited '()))
      (labels ((visit (id)
                 (when (member id visiting :test #'equal)
                   (%graph-fail :cycle "task dependency cycle includes ~s" id))
                 (when (member id visited :test #'equal)
                   (return-from visit nil))
                 (let ((task (%task-in tasks id)))
                   (unless (%active-task-p task)
                     (return-from visit nil))
                   (push id visiting)
                   (dolist (blocker (getf task :blocked-by))
                     (visit blocker))
                   (setf visiting (remove id visiting :test #'equal))
                   (push id visited))))
        (dolist (task tasks)
          (visit (getf task :id))))))
  candidate)
