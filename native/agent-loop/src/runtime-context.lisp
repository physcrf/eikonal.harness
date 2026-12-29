;;;; runtime-context.lisp --- durable projection state for the two loop-owned
;;;; surface messages the system prompt plugin forms
;;;;
;;;; Port of @deepseek-ai/dsh-agent-loop (src/runtime-context.ts).
;;;;
;;;; The system prompt (surface node 0 and any in-history replacement) and the
;;;; dynamic runtime-context snapshot are both derived from the session log and
;;;; both committed by the loop.  What these two classes own is the DECISION, not
;;;; the commit: each answers an uncommitted value, and the driver appends it.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The restore scan reads SESSION-EVENTS, reversed
;;;;     `session.snapshotEvents().toReversed()' is this port's SESSION-EVENTS
;;;;     snapshot reversed.  There is one event feed here, not a live array and a
;;;;     deprecated snapshot beside it.
;;;;
;;;;   The two interfaces are objects
;;;;     `SystemPromptCommit' and `SystemPromptDecisionInput' are classes here.
;;;;     A commit carries MESSAGE and the surface intent (SURFACE-OP and
;;;;     SOURCE-EVENT-SEQS); the decision input carries IN-HISTORY and
;;;;     STARTS-SERIES.  The driver and the tests read them through accessors, so
;;;;     no plist represents either interface inside the loop.
;;;;
;;;;   The node and retained-snapshot states are objects too
;;;;     `SystemPromptNode' and `RuntimeContextSnapshot' replace the
;;;;     `(:SEQ s :TEXT t)' plists this module used to pass around.
;;;;
;;;;   `ctx.on("session/event", …)' is CONTEXT-ON
;;;;     The listener takes `(SESSION EVENT)', which is the order the projection
;;;;     registry's own subscription uses.
;;;;
;;;;   The plugin attribution is the original's own string
;;;;     `SOURCE' reaches the log: every restored scan compares a stored message's
;;;;     plugin against it.  A persisted wire value keeps the original's spelling
;;;;     here, as it does everywhere else in this port, rather than taking one of
;;;;     the short names this port uses for its own internal identifiers.
;;;;
;;;;   `undefined' text is distinguished from the empty string
;;;;     A node whose text is `undefined' — a message whose content is not exactly
;;;;     one text block — is NOT dormant, since the original tests `text !== ""'.
;;;;     `%DORMANT-P' therefore compares with EQUAL against the empty string and
;;;;     lets NIL through as live text.

(in-package #:eikonal.harness.native.agent-loop)

(alexandria:define-constant +source+ "runtime-context"
  :test #'equalp
  :documentation "The producer kind the dynamic runtime-context snapshot is attributed to.")

(alexandria:define-constant +system-prompt-source+ :system-prompt
  :test #'equalp
  :documentation "The native V4 producer kind a rendered system prompt is attributed to.")

(alexandria:define-constant +cleared+ "Current runtime context: none. Earlier runtime-context snapshots no longer apply."
  :test #'equalp
  :documentation "The snapshot text that replaces one whose contributions are all gone.")

;;; ---------------------------------------------------------------------------
;;; Reading the messages the fold looks for
;;; ---------------------------------------------------------------------------

(defun %owned-p (message)
  "Whether MESSAGE is one this module forms as a runtime-context snapshot."
  (eq (message-source-kind (message-source message)) :runtime-context))

(defun %message-text (message)
  "MESSAGE's single text block, or NIL when its content is not exactly one.

The original's `textOf': a message carrying anything but one text block has no
text to compare, which is a different fact from an empty one."
  (let ((content (message-content message)))
    (when (and (= 1 (length content))
               (eq (content-block-type (aref content 0)) :text))
      (content-block-text (aref content 0)))))

(defun %dormant-p (text)
  "Whether TEXT is the empty string, which is what makes a tail node dormant."
  (equal text ""))

(defun %events-newest-first (session)
  "SESSION's committed events, newest first, as typed SESSION-EVENT objects."
  (reverse (coerce (session-events session 0 nil :decode t) 'list)))

;;; ---------------------------------------------------------------------------
;;; The projection interfaces
;;; ---------------------------------------------------------------------------

(defclass system-prompt-node ()
  ((seq :initarg :seq :reader system-prompt-node-seq)
   (text :initarg :text :reader system-prompt-node-text))
  (:documentation
   "One surviving system/message surface node, as SEQ and its TEXT.

TEXT is the empty string for an empty content, NIL when the content is not one
text block, and the block's text otherwise."))

(defclass system-prompt-commit ()
  ((message :initarg :message :reader system-prompt-commit-message)
   (surface-op :initarg :surface-op :reader system-prompt-commit-surface-op)
   (source-event-seqs :initarg :source-event-seqs :initform nil
                      :reader system-prompt-commit-source-event-seqs))
  (:documentation
   "One system prompt the driver should append or replace.

MESSAGE is the typed system message; SURFACE-OP and SOURCE-EVENT-SEQS are what
SESSION-APPEND receives.  A commit is a value the projection returns, not a
plist the driver decodes."))

(defclass system-prompt-decision-input ()
  ((in-history :initarg :in-history :reader system-prompt-decision-input-in-history)
   (starts-series :initarg :starts-series
                  :reader system-prompt-decision-input-starts-series))
  (:documentation
   "The route capability and series facts one system-prompt decision reads."))

(defun make-system-prompt-decision-input (&key in-history starts-series)
  "Build the decision input for the current route and series."
  (make-instance 'system-prompt-decision-input
                 :in-history in-history
                 :starts-series starts-series))

(defclass runtime-context-snapshot ()
  ((seq :initarg :seq :reader runtime-context-snapshot-seq)
   (text :initarg :text :reader runtime-context-snapshot-text))
  (:documentation
   "One retained runtime-context snapshot: the surface selection that owns it and
the exact text it carries."))

;;; ---------------------------------------------------------------------------
;;; The system prompt
;;; ---------------------------------------------------------------------------

(defclass system-prompt-projection ()
  ((session :initarg :session :reader %projection-session))
  (:documentation
   "Decides how a rendered system prompt reaches the surface without owning the
commit.  The first prompt, even empty, reserves surface node 0; a capable
continuing series appends changed nonempty text after the cached history; an
incapable route, broken series, or cleared prompt instead normalizes the first
system node and empties later active nodes."))

(defun make-system-prompt-projection (session)
  "One projection over SESSION."
  (make-instance 'system-prompt-projection :session session))

(defun %system-nodes (projection)
  "The surviving `system/message' nodes in surface order.

Each entry is a SYSTEM-PROMPT-NODE, whose TEXT is the empty string for an empty
content, NIL for a content that is not one text block, and the block's text
otherwise."
  (let ((session (%projection-session projection))
        (nodes '()))
    (loop for seq across (surface-manager-nodes (session-surface session))
          for event = (session-at session seq :decode t)
          when (eq (event-type event) :system/message)
            do (let* ((message (event-message event))
                      (content (message-content message))
                      (text (if (zerop (length content)) "" (%message-text message))))
                 (push (make-instance 'system-prompt-node
                                      :seq seq :text text)
                       nodes)))
    (nreverse nodes)))

(defun %system-replace (seq text)
  "One replacement commit for the system node at SEQ."
  (make-instance 'system-prompt-commit
                 :message (create-system-message text)
                 :surface-op (make-replace-surface-op seq seq)
                 :source-event-seqs (vector seq)))

(defun system-prompt-projection-project (projection rendered input)
  "Reconcile effective text and retained nodes with the prepared route and series.

RENDERED is the fully rendered system prompt, `''` when none is active, and INPUT
is a SYSTEM-PROMPT-DECISION-INPUT carrying the route capability and series facts
for this step.  Answers ordered SYSTEM-PROMPT-COMMIT objects; an empty list means
no update is needed."
  (let* ((nodes (%system-nodes projection))
         (head (first nodes)))
    (if (null head)
        (list (make-instance 'system-prompt-commit
                             :message (create-system-message rendered)
                             :surface-op :append))
        (let ((latest (or (find-if (lambda (node)
                                     (not (%dormant-p
                                           (system-prompt-node-text node))))
                                   nodes :from-end t)
                          head)))
          (if (or (not (system-prompt-decision-input-in-history input))
                  (system-prompt-decision-input-starts-series input)
                  (zerop (length rendered)))
              (let ((updates '()))
                (dolist (node (rest nodes))
                  (unless (%dormant-p (system-prompt-node-text node))
                    (push (%system-replace (system-prompt-node-seq node) "")
                          updates)))
                (unless (equal (system-prompt-node-text head) rendered)
                  (push (%system-replace (system-prompt-node-seq head) rendered)
                        updates))
                (nreverse updates))
              (if (equal (system-prompt-node-text latest) rendered)
                  '()
                  (list (make-instance 'system-prompt-commit
                                       :message (create-system-message rendered)
                                       :surface-op :append))))))))

;;; ---------------------------------------------------------------------------
;;; The runtime-context snapshot
;;; ---------------------------------------------------------------------------

(defclass runtime-context-projection ()
  ((ctx :initarg :ctx :reader %context-projection-ctx)
   (session :initarg :session :reader %context-projection-session)
   ;; `:UNSET' is the original's `undefined' — no snapshot ever existed; `:NONE'
   ;; is its `null' — one existed and none is retained; anything else is a
   ;; RUNTIME-CONTEXT-SNAPSHOT.  A keyword and an object cannot be confused, so
   ;; one slot carries all three states without a sentinel object.
   (retained :initarg :retained :initform :unset :accessor %context-projection-retained))
  (:documentation
   "Tracks the last retained runtime-context snapshot without owning its commit."))

(defun make-runtime-context-projection (ctx session)
  "Restore projection state once, then follow authoritative session events.

CTX is the agent-scoped event context and SESSION the session receiving projected
messages."
  (let ((surface (make-hash-table :test #'eql))
        (retained :unset))
    (loop for seq across (surface-manager-nodes (session-surface session))
          do (setf (gethash seq surface) t))
    ;; The newest retained owned message that still has a surface node is the one
    ;; in force; an owned message outside the surface only proves that one once
    ;; existed, which is the difference between `null' and `undefined'.
    (dolist (event (%events-newest-first session))
      (let ((message (and (eq (event-type event) :user/message)
                          (event-message event))))
        (when (and message (%owned-p message))
          (when (eq retained :unset) (setf retained :none))
          (when (gethash (event-seq event) surface)
            (setf retained
                  (make-instance 'runtime-context-snapshot
                                 :seq (event-seq event)
                                 :text (%message-text message)))
            (return)))))
    (let ((projection (make-instance 'runtime-context-projection
                                     :ctx ctx :session session :retained retained)))
      (host:context-on ctx 'session/event
                         (lambda (session event)
                           (handle-event
                            event
                            (lambda (decoded)
                              (%context-projection-follow
                               projection session decoded)))))
      projection)))

(defun %context-projection-follow (projection subject event)
  "Advance PROJECTION over one committed event of SUBJECT's session."
  (unless (eq subject (%context-projection-session projection))
    (return-from %context-projection-follow nil))
  (let ((message (and (eq (event-type event) :user/message)
                      (event-message event))))
    (if (and message (%owned-p message))
        (setf (%context-projection-retained projection)
              (make-instance 'runtime-context-snapshot
                             :seq (event-seq event)
                             :text (%message-text message)))
        (let ((retained (%context-projection-retained projection)))
          (when (and (typep retained 'runtime-context-snapshot)
                     (is-replacement-surface-event event)
                     (let ((seqs (event-source-event-seqs event)))
                       (and seqs (member (runtime-context-snapshot-seq retained)
                                         seqs :test #'eql))))
            (setf (%context-projection-retained projection) :none)))))
  nil)

(defun runtime-context-projection-project (projection current sections)
  "Create an uncommitted snapshot only when the retained value differs.

CURRENT is the fully rendered dynamic context and SECTIONS the named contributions
that formed it.  Answers a candidate user message, or NIL when no update is
needed."
  (let ((retained (%context-projection-retained projection)))
    (when (and (eq retained :unset) (zerop (length current)))
      (return-from runtime-context-projection-project nil))
    (let ((snapshot (if (zerop (length current)) +cleared+ current)))
      (when (and (typep retained 'runtime-context-snapshot)
                 (equal (runtime-context-snapshot-text retained) snapshot))
        (return-from runtime-context-projection-project nil))
      (create-user-message
       (vector (list :type :text :text snapshot))
       ;; The cleared marker has no contributions left to attribute.
       (if (zerop (length sections))
           (list :kind :runtime-context)
           (list :kind :runtime-context :form :snapshot :sections sections))))))
