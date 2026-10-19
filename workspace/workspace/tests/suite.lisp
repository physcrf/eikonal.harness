;;;; suite.lisp --- paths, accounting, and the durable shapes

(in-package #:eikonal.harness.workspace.workspace/tests)

(def-suite workspace-suite :description "The workspace registry's entity rules.")

(in-suite workspace-suite)

(defun record (&key (path "/w") (title "w") (ids '()) (created-at "t0") (updated-at "t0"))
  (list :path path :title title :session-ids (copy-list ids)
        :created-at created-at :updated-at updated-at))

(defun move-refusal (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (workspace-move-invalid-error (condition)
        (setf caught (workspace-move-invalid-error-message condition))))
    caught))

;;; ---------------------------------------------------------------------------
;;; Paths
;;;

(test a-workspace-path-must-be-fully-qualified
  (is (fully-qualified-workspace-path-p "/home/u/project"))
  (is (not (fully-qualified-workspace-path-p "project")))
  (is (not (fully-qualified-workspace-path-p "./project")))
  (is (not (fully-qualified-workspace-path-p "")))
  ;; Windows: drive-qualified or UNC, never a rooted-but-relative `\foo'.
  (is (fully-qualified-workspace-path-p "C:\\project" :windows))
  (is (fully-qualified-workspace-path-p "C:/project" :windows))
  (is (fully-qualified-workspace-path-p "\\\\server\\share" :windows))
  (is (not (fully-qualified-workspace-path-p "\\project" :windows)))
  (is (not (fully-qualified-workspace-path-p "\\" :windows)))
  (is (not (fully-qualified-workspace-path-p "project" :windows))))

(test the-default-title-is-the-last-segment-or-the-root
  (is (equal "project" (default-workspace-title "/home/u/project")))
  (is (equal "project" (default-workspace-title "/home/u/project/")))
  (is (equal "project" (default-workspace-title "C:\\u\\project" :windows)))
  ;; A root path is titled by its own spelling.
  (is (equal "/" (default-workspace-title "/")))
  (is (equal "C:\\" (default-workspace-title "C:\\" :windows))))

;;; ---------------------------------------------------------------------------
;;; Session accounting
;;;

(test attaching-prepends-and-is-idempotent
  (multiple-value-bind (next changed) (attach-session-record (record :ids '("a")) "b")
    (is (not (null changed)))
    (is (equal '("b" "a") (workspace-record-session-ids next))))
  ;; Attaching an accounted session changes nothing.
  (multiple-value-bind (next changed) (attach-session-record (record :ids '("a")) "a")
    (is (null changed))
    (is (equal '("a") (workspace-record-session-ids next)))))

(test moving-a-session-needs-both-ids-accounted
  (is (search "the session is not accounted"
              (move-refusal (lambda () (insert-session-before (record :ids '("a")) "b")))))
  (is (search "the anchor session is not accounted"
              (move-refusal (lambda ()
                              (insert-session-before (record :ids '("a" "b")) "a" "zz")))))
  ;; Moving before itself is a no-op, not an error.
  (multiple-value-bind (next changed) (insert-session-before (record :ids '("a")) "a" "a")
    (is (null changed))
    (is (equal '("a") (workspace-record-session-ids next)))))

(test moving-reorders-and-reports-whether-it-changed
  ;; No anchor moves to the end.
  (multiple-value-bind (next changed) (insert-session-before (record :ids '("a" "b" "c")) "a")
    (is (not (null changed)))
    (is (equal '("b" "c" "a") (workspace-record-session-ids next))))
  ;; An anchor moves it in front of that session.
  (multiple-value-bind (next changed) (insert-session-before (record :ids '("a" "b" "c")) "c" "a")
    (is (not (null changed)))
    (is (equal '("c" "a" "b") (workspace-record-session-ids next))))
  ;; A move that happens to leave the order alone is not a change.
  (multiple-value-bind (next changed) (insert-session-before (record :ids '("a" "b")) "b" "b")
    (declare (ignore next))
    (is (null changed))))

(test detaching-and-pruning-report-changes
  (multiple-value-bind (next changed) (detach-session-record (record :ids '("a" "b")) "a")
    (is (not (null changed)))
    (is (equal '("b") (workspace-record-session-ids next))))
  (multiple-value-bind (next changed) (detach-session-record (record :ids '("a")) "zz")
    (declare (ignore next))
    (is (null changed)))
  ;; Pruning drops the ids a validation rejects.
  (multiple-value-bind (next changed)
      (prune-account (record :ids '("a" "b" "c")) (lambda (id) (not (equal id "b"))))
    (is (not (null changed)))
    (is (equal '("a" "c") (workspace-record-session-ids next))))
  (multiple-value-bind (next changed) (prune-account (record :ids '("a")) (lambda (id) t))
    (declare (ignore next))
    (is (null changed))))

;;; ---------------------------------------------------------------------------
;;; Durable shapes
;;;

(test a-record-reads-with-its-account-in-order
  (let ((record (workspace-record-from-json
                 (list "path" "/w" "title" "W" "sessionIds" (vector "a" "b")
                       "createdAt" "t0" "updatedAt" "t1"))))
    (is (equal "/w" (workspace-record-path record)))
    (is (equal '("a" "b") (workspace-record-session-ids record)))))

(test a-malformed-record-is-refused
  (let ((caught nil))
    (handler-case (workspace-record-from-json (list "path" "/w" "title" 7
                                                    "sessionIds" (vector)
                                                    "createdAt" "t0" "updatedAt" "t1"))
      (error () (setf caught t)))
    (is (not (null caught)))))

(test the-domain-state-defaults-the-session-sets
  (let ((state (workspace-domain-state-from-json
                (list "initialized" t "workspaceIds" (vector "w1")))))
    (is (eq t (getf state :initialized)))
    (is (equal '("w1") (getf state :workspace-ids)))
    ;; Older records parse unchanged: both sets default to empty.
    (is (null (getf state :archived-session-ids)))
    (is (null (getf state :pinned-session-ids))))
  ;; A pending mutation names its operation.
  (let ((state (workspace-domain-state-from-json
                (list "initialized" nil "workspaceIds" (vector)
                      "pendingMutation" (list "operation" "delete" "workspaceId" "w1")))))
    (is (equal "delete" (getf (getf state :pending-mutation) :operation))))
  ;; An unknown operation is refused.
  (let ((caught nil))
    (handler-case (workspace-domain-state-from-json
                   (list "initialized" t "workspaceIds" (vector)
                         "pendingMutation" (list "operation" "rename" "workspaceId" "w1")))
      (error () (setf caught t)))
    (is (not (null caught)))))

(eikonal.harness.util.test-support:define-test-runner run-tests workspace-suite "Harness workspace entity Common Lisp port")
