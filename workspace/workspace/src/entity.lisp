;;;; entity.lisp --- the workspace record's session accounting
;;;;
;;;; Port of the mutating rules of `packages/workspace/workspace/src/entity.ts'.  The
;;;; original holds a record snapshot and funnels every write through one chain slot; here
;;;; each rule is a function from a record to the next record (or to "unchanged"), which is
;;;; what lets a caller put them on its own chain.
;;;;
;;;; Differences from the original:
;;;;   A record is a plist
;;;;     `(:path … :title … :session-ids ("…") :created-at … :updated-at …)'.
;;;;   "Unchanged" is a second value
;;;;     The original aborts the chain slot with a sentinel when a mutation changes nothing.
;;;;     These functions answer `(values RECORD CHANGED-P)', so the caller can skip the
;;;;     write and the change event without an exception.

(in-package #:eikonal.harness.workspace.workspace)

(define-condition workspace-move-invalid-error (error)
  ((message-text :initarg :message-text :reader workspace-move-invalid-error-message))
  (:report (lambda (condition stream)
             (write-string (workspace-move-invalid-error-message condition) stream))))

(defun %ids (record) (getf record :session-ids))

(defun %with-ids (record ids)
  (let ((copy (copy-list record)))
    (setf (getf copy :session-ids) ids)
    copy))

(defun attach-session-record (record session-id)
  "RECORD with SESSION-ID first, answering `(values RECORD CHANGED-P)'.

Attaching is idempotent and prepends: a newly attached session is the one the user just
opened, so it becomes the newest entry rather than the last.  The header validation the
original performs before this is the caller's, because it reads persistence."
  (if (member session-id (%ids record) :test #'equal)
      (values record nil)
      (values (%with-ids record (cons session-id (copy-list (%ids record)))) t)))

(defun insert-session-before (record session-id &optional before-session-id)
  "RECORD with SESSION-ID moved before BEFORE-SESSION-ID, or to the end when absent.

The session and a stated anchor must both be accounted; moving a session before itself is
a no-op.  Answers `(values RECORD CHANGED-P)' — an order that does not actually change is
not a change."
  (let ((ids (%ids record))
        (path (getf record :path)))
    (unless (member session-id ids :test #'equal)
      (error 'workspace-move-invalid-error
             :message-text (format nil "cannot move session '~a' in workspace '~a': the session is not accounted"
                                   session-id path)))
    (when (and before-session-id (not (member before-session-id ids :test #'equal)))
      (error 'workspace-move-invalid-error
             :message-text
             (format nil "cannot move session '~a' before '~a' in workspace '~a': the anchor session is not accounted"
                     session-id before-session-id path)))
    (cond
      ((equal before-session-id session-id) (values record nil))
      (t
       (let* ((without (remove session-id ids :test #'equal))
              (position (if before-session-id
                            (position before-session-id without :test #'equal)
                            (length without)))
              (reordered (append (subseq without 0 position)
                                 (list session-id)
                                 (nthcdr position without))))
         (if (equal reordered ids)
             (values record nil)
             (values (%with-ids record reordered) t)))))))

(defun detach-session-record (record session-id)
  "RECORD without SESSION-ID, answering `(values RECORD CHANGED-P)'."
  (if (member session-id (%ids record) :test #'equal)
      (values (%with-ids record (remove session-id (%ids record) :test #'equal)) t)
      (values record nil)))

(defun prune-account (record keep-p)
  "RECORD's account filtered by KEEP-P, answering `(values RECORD CHANGED-P)'.

The registry prunes on every write: an account entry whose session can no longer be
validated against the workspace's canonical path must not keep its slot, or a deleted
directory would leave a workspace whose list never shrinks."
  (let* ((ids (%ids record))
         (kept (remove-if-not keep-p ids)))
    (if (equal kept ids)
        (values record nil)
        (values (%with-ids record kept) t))))
