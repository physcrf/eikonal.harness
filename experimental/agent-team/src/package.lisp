;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.agent-team
  (:use #:cl)
  (:export
   #:scopes-overlap-p
   #:task-ready-p
   #:project-task-view
   #:+task-statuses+
   #:+member-name-pattern+ #:member-name-p
   #:team-member-not-found #:team-member-not-found-name #:team-member-not-found-code
   #:resolve-active-member
   #:pending-inbox-messages #:message-accepted-p
   #:team-task-graph-error #:team-task-graph-error-message
   #:team-task-graph-error-violation
   #:assert-task-graph-candidate
   #:+team-event-types+ #:team-event-p
   #:empty-team-state #:apply-team-event
   #:team-invalid-argument #:team-invalid-argument-message
   #:team-invalid-argument-code
   #:team-invalid-write-scope #:team-invalid-write-scope-value
   #:team-invalid-write-scope-code
   #:required-text #:write-scope
   #:interrupt-decision
   #:live-children-by-root
   #:+max-member-name-length+ #:+max-text-length+ #:+member-contexts+
   #:member-name #:validate-spawn-request #:spawn-admission #:spawn-caller-refusal))
