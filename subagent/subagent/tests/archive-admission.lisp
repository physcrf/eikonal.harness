;;;; archive-admission.lisp --- the durable-lineage walk behind archive admission

(in-package #:eikonal.harness.subagent.subagent/tests)

(in-suite subagent-suite)

(defclass lineage-agent (agent) ())

(defun lineage-agent (id parent origin status)
  "One live agent whose durable header carries PARENT, ORIGIN, and STATUS."
  (make-instance 'lineage-agent
                 :id id
                 :session (session-create id
                                          :header (append (list :version 4 :id id :created-at 0
                                                                :is-seeded nil)
                                                          (when parent (list :parent-session parent))
                                                          (when origin (list :origin origin))
                                                          (when parent (list :delegation-depth 1))))
                 :inbox (list)
                 :status status))

(test only-running-subagent-lineage-descendants-are-reported
  (let* ((root (lineage-agent "root" nil nil :running))
         (child (lineage-agent "child" "root" :subagent :running))
         (stopped (lineage-agent "stopped" "root" :subagent :idle))
         (fork (lineage-agent "fork" "root" nil :running))
         ;; A stopped child's running grandchild still counts.
         (grandchild (lineage-agent "grandchild" "stopped" :subagent :running)))
    (let ((descendants (running-subagent-descendants
                        (list root child stopped fork grandchild) "root")))
      (is (equal '("child" "grandchild")
                 (mapcar #'agent-id descendants))))
    ;; Breadth-first: a deeper running child appears after its shallower sibling.
    (let* ((root (lineage-agent "root" nil nil :running))
           (shallow (lineage-agent "shallow" "root" :subagent :running))
           (deep (lineage-agent "deep" "shallow" :subagent :running))
           (sibling (lineage-agent "sibling" "root" :subagent :running)))
      (is (equal '("shallow" "sibling" "deep")
                 (mapcar #'agent-id
                         (running-subagent-descendants
                          (list root shallow deep sibling) "root")))))))

(test a-lineage-loop-is-followed-once
  (let* ((a (lineage-agent "a" "b" :subagent :running))
         (b (lineage-agent "b" "a" :subagent :running)))
    (is (equal '("a") (mapcar #'agent-id
                              (running-subagent-descendants (list a b) "b"))))))

(test activity-items-carry-the-label-when-one-can-be-read
  (let* ((root (lineage-agent "root" nil nil :running))
         (child (lineage-agent "child" "root" :subagent :running))
         (agents (list root child)))
    ;; The id alone without a label reader.
    (is (equal '((:id "child"))
               (subagent-activity-items agents "root")))
    ;; The label when the reader answers one.
    (is (equal '((:id "child" :label "Reviewer"))
               (subagent-activity-items agents "root"
                                        (lambda (agent)
                                          (declare (ignore agent))
                                          "Reviewer"))))
    ;; A damaged descriptor degrades to the id rather than failing the report.
    (is (equal '((:id "child"))
               (subagent-activity-items agents "root"
                                        (lambda (agent)
                                          (declare (ignore agent))
                                          (error "damaged descriptor")))))))
