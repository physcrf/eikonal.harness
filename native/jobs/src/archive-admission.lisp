;;;; archive-admission.lisp --- the jobs a Session owns, and stopping them
;;;;
;;;; Port of `packages/jobs/jobs/src/archive-admission.ts' minus its two Workspace
;;;; registry listeners: which background jobs a Session owns that have not
;;;; settled, and the activity items an archive reports.
;;;;
;;;; Differences from the original:
;;;;   The listeners are not installed
;;;;     `workspace/session-activity' and `workspace/session-stop' belong to the
;;;;     Workspace registry, which this port has not ported.  What is here is the
;;;;     pair they call: RUNNING-JOBS and JOB-ACTIVITY-ITEMS.
;;;;   The owner is a session id
;;;;     `registry.list(owner)' takes the reading agent in this port, so the
;;;;     filter compares each snapshot's owner session with the asked Session; an
;;;;     unowned job in the same listing belongs to nobody.

(in-package #:eikonal.harness.native.jobs)

(defun running-jobs (registry owner)
  "The jobs OWNER, a session id, owns that have not settled.

Answers snapshots in registration order.  A job is running while its status is
`:RUNNING' or `:STOPPING'."
  (remove-if-not (lambda (snapshot)
                   (and (equal (job-snapshot-owner-session snapshot) owner)
                        (member (job-snapshot-status snapshot) '(:running :stopping))))
                 (job-registry-list registry)))

(defun job-activity-items (registry owner)
  "The activity items an archive reports for OWNER's live jobs.

Each item names the job and its label, which is what a client lists while it
warns that archiving will stop the work."
  (mapcar (lambda (snapshot)
            (let ((label (job-snapshot-label snapshot)))
              (if label
                  (list :id (job-snapshot-id snapshot) :label label)
                  (list :id (job-snapshot-id snapshot)))))
          (running-jobs registry owner)))
