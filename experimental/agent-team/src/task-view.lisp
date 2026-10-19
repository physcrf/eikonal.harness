;;;; task-view.lisp --- one team task's derived view
;;;;
;;;; Port of `packages/experimental/agent-team/src/task-view.ts': the readiness rule, the
;;;; owner's display name, and the advisory write-scope overlaps a board shows.
;;;;
;;;; Differences from the original:
;;;;   State and task are plists
;;;;     `(:id ROOT :members ((:id … :name …) …) :tasks ((:id … :status … :blocked-by (…)
;;;;     :write-scopes (…)) …))' is the projection state, and a task carries `:revision',
;;;;     `:subject', `:description', `:status', `:owner-id'.
;;;;   A warning is text
;;;;     The original collects a `Set<string>'; the view carries the same strings in order.

(in-package #:eikonal.harness.experimental.agent-team)

(defparameter +task-statuses+ '(:pending :in_progress :completed)
  "Every status a durable task may carry.")

(defun %with-prefix-p (path prefix)
  "Whether PATH is PREFIX or lies under it, on path components."
  (or (equal path prefix)
      (and (> (length path) (length prefix))
           (equal (subseq path 0 (length prefix)) prefix)
           (char= (char path (length prefix)) #\/))))

(defun scopes-overlap-p (left right)
  "Whether two normalized write scopes contain one another."
  (or (%with-prefix-p left right) (%with-prefix-p right left)))

(defun task-ready-p (state task)
  "Whether every blocker TASK names has completed.

A blocker the state does not describe is not completed: readiness never assumes a
missing task finished."
  (every (lambda (id)
           (let ((blocker (find id (getf state :tasks)
                                :key (lambda (candidate) (getf candidate :id))
                                :test #'equal)))
             (and blocker (eq (getf blocker :status) :completed))))
         (getf task :blocked-by)))

(defun %owner-name (state task)
  "The display name of TASK's owner, `lead' for the root, or NIL when unowned."
  (let ((owner (getf task :owner-id)))
    (cond
      ((null owner) nil)
      ((equal owner (getf state :id)) "lead")
      (t (let ((member (find owner (getf state :members)
                             :key (lambda (candidate) (getf candidate :id))
                             :test #'equal)))
           (and member (getf member :name)))))))

(defun %write-scope-warnings (state task)
  "The overlaps TASK's write scopes have with other in-progress tasks."
  (let ((warnings '()))
    (dolist (other (getf state :tasks))
      (when (and (not (equal (getf other :id) (getf task :id)))
                 (eq (getf other :status) :in_progress)
                 (some (lambda (left)
                         (some (lambda (right) (scopes-overlap-p left right))
                               (getf other :write-scopes)))
                       (getf task :write-scopes)))
        (push (format nil "write scopes overlap with ~a" (getf other :id)) warnings)))
    (nreverse warnings)))

(defun project-task-view (state task)
  "TASK's detached view: owner name, readiness, and advisory overlaps.

Readiness is `pending' plus every blocker completed; a task already running or done is
never ready again, which is what keeps a board from offering work twice."
  (let ((owner-name (%owner-name state task)))
    (append (list :id (getf task :id)
                  :revision (getf task :revision)
                  :subject (getf task :subject)
                  :description (getf task :description)
                  :status (getf task :status)
                  :blocked-by (copy-list (getf task :blocked-by))
                  :write-scopes (copy-list (getf task :write-scopes)))
            (when owner-name (list :owner-name owner-name))
            (list :ready (and (eq (getf task :status) :pending)
                              (task-ready-p state task))
                  :write-scope-warnings (%write-scope-warnings state task)))))
