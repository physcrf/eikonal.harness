;;;; validation.lisp --- the released-v3 logical validator
;;;;
;;;; Port of packages/session/session-format-v2-to-v3/src/validation.ts.
;;;;
;;;; A physical codec answers rows; this file decides whether the artifact those
;;;; rows add up to is one a current build may construct a Session from.  The
;;;; header is the released-v2 header with a third version, so it is validated by
;;;; delegating the shared members to the v1-to-v2 validator.  The body is walked
;;;; once, checking V3 ownership: a system message must sit inside the open step,
;;;; the first system head is protected from ordinary replacement and from
;;;; compaction, and a replacement system message must replace exactly that head.
;;;; A private projection then renames the V3-only vocabulary back to the
;;;; released names — `tool/ptc-dispatch*' to `tool/code-dispatch*',
;;;; `system/message' to a host `user/message' — so the frozen v1-to-v2
;;;; relationship walk can validate the artifact without a second copy of it.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Event members are keywords and state is plists
;;;;     `event.type' is GETF :TYPE; an `append' surface operation is :APPEND; the
;;;;     open step is a plist read with GETF.  A type-name interpolation is
;;;;     %TEXT.
;;;;   The installed vocabulary is a predicate
;;;;     `knownEventTypes' is a JavaScript Set and a predicate function here,
;;;;     called as (FUNCALL … TYPE) and answering T or NIL.
;;;;   `assertV3EventAdmission' refuses required retired tags
;;;;     See `payload.lisp' for the one refusal this file re-uses.
;;;;   The private projection never escapes
;;;;     `relationshipEvent' answers copies that are handed only to
;;;;     RESTORE-RELEASED-V2-ARTIFACT; the artifact this function answers is the
;;;;     caller's own.

(in-package #:eikonal.harness.session.session-format-v2-to-v3)

(defun assert-released-v3-header (header)
  "Validate the logical header of a v3 artifact with the released-v2 fields."
  (unless (eql (%field header :version) 3)
    (error 'session-format-error :message "expected format v3 header"))
  (assert-released-v2-header
   (let ((copy (copy-list header)))
     (setf (getf copy :version) 2)
     copy))
  nil)

(defun %tool-result-error (event)
  "Refuse a tool result whose error metadata disagrees with its message, and
answer the event the frozen relationship walk should see.

Only the private frozen repair check reads the target sequence, so a tagged
TOOL_NOT_STARTED repair has its identity rewritten to the promoted position."
  (let ((data (%field event :data)))
    (if (not (and (%member-present-p data :error)
                  (%record (%field data :error) "tool error")))
        event
        (let* ((error (%field data :error))
               (message (%field data :message))
               (source (and (is-session-format-json-object message)
                            (%field message :source)))
               (call-id (and (is-session-format-json-object source)
                             (%field source :call-id)))
               (id (and (is-session-format-json-object message) (%field message :id))))
          (if (or (not (equal (%field error :code) "TOOL_NOT_STARTED"))
                  (not (%is-repair-identity id call-id)))
              event
              (let* ((message-copy (copy-list message))
                     (data-copy (copy-list data))
                     (copy (copy-list event)))
                (setf (getf message-copy :id)
                      (format nil "interrupted-tool-result-~a-~a" call-id (%field event :seq)))
                (setf (getf data-copy :message) message-copy)
                (setf (getf copy :data) data-copy)
                copy))))))

(defun relationship-event (event)
  "Project one V3 event into the private view the frozen relationship walk reads."
  (let ((type (%field event :type)))
    (case type
      (:tool/ptc-dispatch-start
       (let ((copy (copy-list event))) (setf (getf copy :type) :tool/code-dispatch-start) copy))
      (:tool/ptc-dispatch
       (let ((copy (copy-list event))) (setf (getf copy :type) :tool/code-dispatch) copy))
      ((:tool/code-dispatch-start :tool/code-dispatch)
       (assert-v3-event-admission event)
       (let ((copy (copy-list event))) (setf (getf copy :type) :v3/opaque-released-event) copy))
      (:system/message
       (let* ((message (%record (%field (%record (%field event :data) "system data")
                                         :message)
                                "system message"))
              (message-copy (copy-list message))
              (copy (copy-list event)))
         (setf (getf message-copy :role) :user)
         (setf (getf copy :type) :user/message)
         (setf (getf copy :data) message-copy)
         copy))
      (:tool/result (%tool-result-error event))
      (t event))))

(defun restore-released-v3-artifact (artifact known-event-types)
  "Restore a detached v3 artifact against the installed build's own vocabulary.

KNOWN-EVENT-TYPES is the installed vocabulary as a predicate.  The V3 envelope,
the protected system head, and the inherited cut are all validated here, and the
frozen v1-to-v2 relationship walk runs on a private projection.  The answer is
ARTIFACT, the artifact this validated."
  (assert-released-v3-header (%field artifact :header))
  (let ((step nil)
        (head nil)
        (has-surface nil)
        (events (%field artifact :events))
        (incoming (make-array 0 :adjustable t :fill-pointer 0)))
    (loop for index from 0 below (length events)
          for event = (aref events index)
          for type = (%field event :type)
          do (assert-v3-event-admission event)
             (assert-v3-event event known-event-types)
             (cond
                 ((eq type :step/start)
                  (let ((record (%record (%field event :data) (%text type))))
                    (setf step (list :turn (%field record :turn) :step (%field record :step)))))
                 ((member type '(:step/end :turn/end) :test #'eq)
                  (setf step nil)))
               (when (eq type :system/message)
                 (let ((record (%record (%field event :data) "system/message")))
                   (when (or (null step)
                             (not (equal (%field step :turn) (%field record :turn)))
                             (not (equal (%field step :step) (%field record :step))))
                     (error 'session-format-error
                            :message "system/message does not match an open step"))
                   (when (and has-surface (null head))
                     (error 'session-format-error
                            :message "system/message requires a protected first surface head"))
                   (if (eq (%field event :surface-op) :append)
                       (unless has-surface (setf head (%field event :seq)))
                       (let ((replace (%record (%field event :surface-op) "system replacement")))
                         (when (or (equal (%field replace :start-seq) head)
                                   (equal (%field replace :end-seq) head))
                           (unless (and (equal (%field replace :start-seq) head)
                                        (equal (%field replace :end-seq) head))
                             (error 'session-format-error
                                    :message "system/message must replace exactly the current system head"))
                           (setf head (%field event :seq)))))))
               (when (and (member type +surface-types+ :test #'eq)
                          (not (eq (%field event :surface-op) :append)))
                 (let ((replace (%record (%field event :surface-op) "surface replacement")))
                   (when (or (equal (%field replace :start-seq) head)
                             (equal (%field replace :end-seq) head))
                     (error 'session-format-error
                            :message "surface replacement cannot shadow the protected system head"))))
               (when (member type '(:compaction/prune :compaction/summary) :test #'eq)
                 (let* ((record (%record (%field event :data) (%text type)))
                        (seqs (%field record :shadowed-seqs)))
                   (when (and (%array-p seqs)
                              (loop for seq across seqs thereis (equal seq head)))
                     (error 'session-format-error
                            :message "compaction cannot shadow the protected system head"))))
               (when (member type +surface-types+ :test #'eq)
                 (setf has-surface t))
               (let ((projected (relationship-event event)))
                 (vector-push-extend
                  (if (or (not (member type +surface-types+ :test #'eq))
                          (eq (%field event :surface-op) :append))
                      projected
                      (let* ((replace (%field event :surface-op))
                             (copy (copy-list projected)))
                        (setf (getf copy :surface-op)
                              (list :op :replace
                                    :start (%field replace :start-seq)
                                    :end (%field replace :end-seq)))
                        copy))
                  incoming)))
    (let ((projected-header (copy-list (%field artifact :header)))
          (projected-artifact (copy-list artifact)))
      (setf (getf projected-header :version) 2)
      (setf (getf projected-artifact :header) projected-header)
      (setf (getf projected-artifact :events) (subseq incoming 0))
      (restore-released-v2-artifact projected-artifact known-event-types 3))
    artifact))
