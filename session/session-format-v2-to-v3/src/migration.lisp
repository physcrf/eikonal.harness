;;;; migration.lisp --- the adjacent v2-to-v3 migration
;;;;
;;;; Port of packages/session/session-format-v2-to-v3/src/migration.ts.
;;;;
;;;; Released v2 recorded a provider request's system prompt inside the request
;;;; header, re-sent it on every changed request, and spelled the code-mode
;;;; dispatch vocabulary `tool/code-dispatch'.  Released v3 promotes the prompt to
;;;; its own `system/message' surface event at the head of the conversation,
;;;; remaps the local sequence references that insertion shifts, and renames the
;;;; PTC vocabulary and its plugin attribution.  One stage walks the source in
;;;; order, emitting each settled target event synchronously.
;;;;
;;;; Two rules keep the promotion lossless.  A generated system message is
;;;; emitted only inside an open step, so chronology cannot be reordered; and a
;;;; message identity it generates may not collide with one the source already
;;;; carries, in either order, which is why identity observation happens before
;;;; any event is transformed.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Event members are keywords and state is a structure
;;;;     `event.type' is GETF :TYPE; a surface operation that is `append' is the
;;;;     keyword :APPEND.  The stage's mutable state is one structure read with
;;;;     accessors rather than a JavaScript class, and the sequence mapping is an
;;;;     adjustable vector with a fill pointer.
;;;;   The generated system id digest is MD5
;;;;     See `helpers.lisp'; the identity string itself is built with this port's
;;;;     JSON writer, which spells a keyword by its downcased name.
;;;;   A foreign delivery watermark is a flag plus a number
;;;;     `lastForeignDeliverySeq' may be zero, so absence is carried by a flag
;;;;     beside the number.
;;;;   `Object.hasOwn' is a plist walk
;;;;     Whether a member is present at all is %MEMBER-PRESENT-P.

(in-package #:eikonal.harness.session.session-format-v2-to-v3)

;;; ---------------------------------------------------------------------------
;;; The migration declaration
;;; ---------------------------------------------------------------------------

(defun migrate-v2-header (header)
  "Bump one validated released-v2 header to v3, renaming the code preset."
  (assert-released-v2-header header)
  (let ((copy (copy-list header)))
    (setf (getf copy :version) 3)
    (when (equal (%field header :agent-preset) "code")
      (setf (getf copy :agent-preset) "ptc"))
    copy))

;;; ---------------------------------------------------------------------------
;;; The state
;;; ---------------------------------------------------------------------------

(defstruct (v2-to-v3-state (:constructor %make-v2-to-v3-state (input)))
  "The mutable state one v2-to-v3 stage carries."
  input
  (mapping (make-array 8 :adjustable t :fill-pointer 0))
  (original-ids (make-hash-table :test #'equal))
  (generated-ids (make-hash-table :test #'equal))
  (target-seq 0)
  source-cut
  target-cut
  last-foreign-delivery-seq
  (foreign-delivery-p nil)
  step
  head
  (prompt ""))

;;; ---------------------------------------------------------------------------
;;; Message identities
;;; ---------------------------------------------------------------------------

(defun observe-message-ids (state event)
  "Record the source message identities one event carries.

A generated identity is checked here before any event is transformed, so a
collision is caught in either order rather than only when the generated message
happens to follow the source one."
  (let* ((type (%field event :type))
         (data (%record (%field event :data) (%text type)))
         (messages (cond ((eq type :user/message) (vector data))
                         ((member type '(:assistant/message :tool/result) :test #'eq)
                          (vector (%record (%field data :message) "message")))
                         ((eq type :agent/inbox/spliced) (%field data :inserted))
                         ((eq type :session/title-llm-request) (%field data :messages))
                         (t nil))))
    (loop for message across (or messages #())
          for id = (%field message :id)
          do (when (gethash id (v2-to-v3-state-generated-ids state))
               (error 'session-format-unsupported-migration-error
                      :message "source message id collides with a generated system message id"))
             (setf (gethash id (v2-to-v3-state-original-ids state)) t)))
  nil)

;;; ---------------------------------------------------------------------------
;;; PTC renaming
;;; ---------------------------------------------------------------------------

(defun rename-message-source (message)
  "Rename the code-mode plugin attribution on one message, or answer it unchanged."
  (let ((source (%field message :source)))
    (if (and (is-session-format-json-object source)
             (eq (%field source :kind) :plugin)
             (equal (%field source :plugin) "tools-code-mode"))
        (let ((source-copy (copy-list source))
              (copy (copy-list message)))
          (setf (getf source-copy :plugin) "tools-ptc")
          (setf (getf copy :source) source-copy)
          copy)
        message)))

(defun rename-ptc-event (event)
  "Rename one source event's code-mode vocabulary into the PTC vocabulary."
  (let ((type (%field event :type)))
    (case type
      (:agent-preset/selected
       (let ((data (%record (%field event :data) (%text type))))
         (if (equal (%field data :agent-preset) "code")
             (let ((data-copy (copy-list data))
                   (copy (copy-list event)))
               (setf (getf data-copy :agent-preset) "ptc")
               (setf (getf copy :data) data-copy)
               copy)
             event)))
      (:tool/code-dispatch-start
       (let ((copy (copy-list event))) (setf (getf copy :type) :tool/ptc-dispatch-start) copy))
      (:tool/code-dispatch
       (let ((copy (copy-list event))) (setf (getf copy :type) :tool/ptc-dispatch) copy))
      (:user/message
       (let* ((data (%record (%field event :data) (%text type)))
              (renamed (rename-message-source data)))
         (if (eq renamed data)
             event
             (let ((copy (copy-list event))) (setf (getf copy :data) renamed) copy))))
      ((:agent/inbox/spliced :session/title-llm-request)
       (let* ((data (%record (%field event :data) (%text type)))
              (key (if (eq type :agent/inbox/spliced) :inserted :messages))
              (messages (%field data key)))
         (if (not (%array-p messages))
             event
             (let ((renamed (map 'vector #'rename-message-source messages)))
               (if (equal renamed messages)
                   event
                   (let ((data-copy (copy-list data))
                         (copy (copy-list event)))
                     (setf (getf data-copy key) renamed)
                     (setf (getf copy :data) data-copy)
                     copy))))))
      (t event))))

;;; ---------------------------------------------------------------------------
;;; Generated system messages
;;; ---------------------------------------------------------------------------

(defun emit-system (state prompt anchor context)
  "Emit one generated system message at the current target position."
  (when (null (v2-to-v3-state-step state))
    (error 'session-format-unsupported-migration-error
           :message "format v2 changed request prompt outside an open step cannot retain source chronology"))
  (let* ((source-header (getf (v2-to-v3-state-input state) :source-header))
         (identity (json-stringify (vector "session-format-v2-to-v3"
                                          (%field source-header :id)
                                          (%field anchor :seq)
                                          (%field anchor :type))))
         (id (concatenate 'string "v2-to-v3-system-" (%identity-digest identity))))
    (when (or (gethash id (v2-to-v3-state-original-ids state))
              (gethash id (v2-to-v3-state-generated-ids state)))
      (error 'session-format-unsupported-migration-error
             :message "generated system message id collides with an existing message id"))
    (setf (gethash id (v2-to-v3-state-generated-ids state)) t)
    (let* ((seq (v2-to-v3-state-target-seq state))
           (head (v2-to-v3-state-head state))
           (step (v2-to-v3-state-step state))
           (surface (if (null head)
                        :append
                        (list :op :replace :start head :end head)))
           (message (list :id id
                          :role :system
                          :source (list :kind :plugin
                                        :plugin "@deepseek-ai/dsh-system-prompt")
                          :content (if (string= prompt "")
                                       #()
                                       (vector (list :type :text :text prompt)))))
           (generated (append (list :type :system/message
                                    :seq seq
                                    :time (%field anchor :time)
                                    :data (list :turn (%field step :turn)
                                                :step (%field step :step)
                                                :message message)
                                    :surface-op surface)
                              (when head
                                (list :source-event-seqs (vector head))))))
      (incf (v2-to-v3-state-target-seq state))
      (emit-event context (canonicalize-transformed-event generated))
      (setf (v2-to-v3-state-head state) seq)
      (setf (v2-to-v3-state-prompt state) prompt)))
  nil)

;;; ---------------------------------------------------------------------------
;;; Transforming one event
;;; ---------------------------------------------------------------------------

(defun transform-v2-event (state event context)
  "Transform one released-v2 source event into zero or more v3 target events."
  (unless (eql (%field event :seq) (fill-pointer (v2-to-v3-state-mapping state)))
    (error 'session-format-error
           :message "format v2 source events must be dense"))
  (assert-event event 2)
  (observe-message-ids state event)
  (let* ((type (%field event :type))
         (data (%record (%field event :data) (%text type)))
         (source event))
    (when (eq type :request/header)
      (let* ((header (%record (%field data :header) "request header"))
             (system (%field header :system))
             (prompt (if (stringp system) system ""))
             (rest (loop for (key value) on header by #'cddr
                         unless (eq key :system) append (list key value)))
             (data-copy (copy-list data)))
        (when (not (string= prompt (v2-to-v3-state-prompt state)))
          (emit-system state prompt event context))
        (setf (getf data-copy :header) rest)
        (setf source (let ((copy (copy-list event)))
                       (setf (getf copy :data) data-copy)
                       copy))))
    (when (and (member type +surface-types+ :test #'eq)
               (null (v2-to-v3-state-head state)))
      (error 'session-format-unsupported-migration-error
             :message "format v2 surface before first step cannot acquire a system head without changing chronology"))
    (when (and (eq type :session/end-seed) (eq (%field data :inherited) t))
      (unless (eq (%field (getf (v2-to-v3-state-input state) :source-header) :is-seeded) t)
        (error 'session-format-error
               :message "format v2 unseeded Session contains an inherited end-seed marker"))
      (setf (v2-to-v3-state-source-cut state) (%field event :seq))
      (setf (v2-to-v3-state-target-cut state) (v2-to-v3-state-target-seq state)))
    (when (eq type :session-log-deepseek/delivery-accepted)
      (when (eql (%field data :session-format-version) 3)
        (error 'session-format-error
               :message "format v2 delivery marker claims target format v3"))
      (when (and (eql (%field data :session-format-version) 2)
                 (not (equal (%field data :session-id)
                             (%field (getf (v2-to-v3-state-input state) :source-header) :id))))
        (setf (v2-to-v3-state-last-foreign-delivery-seq state) (%field event :seq))
        (setf (v2-to-v3-state-foreign-delivery-p state) t)))
    (let ((target (remap-event source
                               (v2-to-v3-state-target-seq state)
                               (v2-to-v3-state-mapping state))))
      (vector-push-extend (v2-to-v3-state-target-seq state)
                          (v2-to-v3-state-mapping state))
      (incf (v2-to-v3-state-target-seq state))
      (emit-event context (canonicalize-transformed-event (rename-ptc-event target))))
    (cond
      ((eq type :step/start)
       (setf (v2-to-v3-state-step state)
             (list :turn (%field data :turn) :step (%field data :step)))
       (when (null (v2-to-v3-state-head state))
         (emit-system state "" event context)))
      ((or (eq type :step/end) (eq type :turn/end))
       (setf (v2-to-v3-state-step state) nil))))
  nil)

(defun transform-v2-run (state run context)
  "Transform one compact source run by expanding it through the stage."
  (map nil (lambda (event) (transform-v2-event state event context))
       (funcall (session-format-event-run-expand run)))
  nil)

(defun finish-v2-migration (state context)
  "Settle the source cut and answer the exact target inherited cut."
  (declare (ignore context))
  (let* ((input (v2-to-v3-state-input state))
         (source-cut (session-format-count (v2-to-v3-state-source-cut state)
                                           "format v2 inherited end-seed marker"))
         (stated (%field input :source-inherited-event-count)))
    (when (and stated (not (eql stated source-cut)))
      (error 'session-format-error
             :message "format v2 inherited end-seed marker disagrees with its source cut"))
    (when (and (v2-to-v3-state-foreign-delivery-p state)
               (or (not (%member-present-p (getf input :source-header) :parent-session))
                   (>= (v2-to-v3-state-last-foreign-delivery-seq state) source-cut)))
      (error 'session-format-error
             :message "current-generation delivery marker names the wrong Session"))
    (session-format-count (v2-to-v3-state-target-cut state)
                          "format v3 inherited event count")))

;;; ---------------------------------------------------------------------------
;;; Building the stage
;;; ---------------------------------------------------------------------------

(defun make-v2-to-v3-stage (input)
  "Build the stage for one v2 source artifact."
  (assert-released-v2-header (getf input :source-header))
  (let* ((seeded (eq (%field (getf input :source-header) :is-seeded) t))
         (state (%make-v2-to-v3-state input)))
    (setf (v2-to-v3-state-source-cut state) (if seeded nil 0))
    (setf (v2-to-v3-state-target-cut state) (if seeded nil 0))
    (make-session-format-migration-stage
     :header-inherited-event-count (if seeded nil 0)
     :transform-event (lambda (event context)
                        (transform-v2-event state event context))
     :transform-run (lambda (run context)
                      (transform-v2-run state run context))
     :finish (lambda (context) (finish-v2-migration state context)))))

(defparameter session-format-v2-to-v3
  (define-session-format-migration
   (make-session-format-migration
    :name "@deepseek-ai/dsh-session-format-v2-to-v3"
    :from-version 2
    :to-version 3
    :migrate-header #'migrate-v2-header
    :create-stage #'make-v2-to-v3-stage
    :validate-target-header #'assert-released-v3-header))
  "Adjacent migration that promotes v2 system prompts and canonicalises V3.")
