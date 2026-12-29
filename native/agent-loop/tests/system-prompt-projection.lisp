;;;; system-prompt-projection.lisp --- the promise projection, driven directly
;;;;
;;;; One test per upstream `it' in `system-prompt-projection.spec.ts'.  The
;;;; projection landed with the projection layer (`src/runtime-context.lisp'), and
;;;; the upstream spec drives it directly rather than through a turn: it appends to
;;;; a real session, asks the projection what it would commit, commits that, and
;;;; then reads the log back.  Every step is synchronous upstream too, so nothing
;;;; here is translated — the only change is that a commit answers its event rather
;;;; than a `seq', which is what this port's append already answers.
;;;;
;;;; The route facts the original threads through as `SystemPromptDecisionInput'
;;;; are SYSTEM-PROMPT-DECISION-INPUT objects here, named once below.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

(defparameter +replacing+ (make-system-prompt-decision-input
                           :in-history nil :starts-series nil)
  "A route that cannot carry cached history: changes fold into the head node.")
(defparameter +continuing+ (make-system-prompt-decision-input
                            :in-history t :starts-series nil)
  "A route that can carry cached history while the series continues.")
(defparameter +new-series+ (make-system-prompt-decision-input
                            :in-history t :starts-series t)
  "A route at a series start, which already pays for the cache.")

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun prompt-session (ctx id)
  "One session named ID in CTX's store."
  (create-session ctx id))

(defun append-user-message (session text)
  "Append one user message naming TEXT as a surface node, answering its event."
  (session-append session :user/message (user-text text) :surface-op :append))

(defun commit-prompt (session turn decision)
  "Commit DECISION's system message at TURN, answering the appended event."
  (unless decision
    (error "expected a system prompt commit"))
  (session-append session :system/message
                  (list :turn turn :step 1
                        :message (system-prompt-commit-message decision))
                  :surface-op (system-prompt-commit-surface-op decision)
                  :source-event-seqs
                  (system-prompt-commit-source-event-seqs decision)))

(defun commit-intent (commit)
  "COMMIT's surface intent as the plist the wire assertions compare."
  (append (list :surface-op (system-prompt-commit-surface-op commit))
          (let ((seqs (system-prompt-commit-source-event-seqs commit)))
            (when seqs (list :source-event-seqs seqs)))))

(defun replace-of (seq)
  "The surface intent that replaces SEQ with itself."
  (list :surface-op (make-replace-surface-op seq seq)
        :source-event-seqs (vector seq)))

(defun content-of (decision)
  "DECISION's message content, as a list."
  (coerce (message-content (system-prompt-commit-message decision)) 'list))

(defun text-blocks (message)
  "The text every block of MESSAGE carries, in order."
  (loop for block across (message-content message)
        collect (getf block :text)))

(defun system-texts (session)
  "The text blocks of every system message SESSION derives, in order."
  (loop for message across (session-derive-messages session)
        when (eq (message-role message) :system)
          collect (text-blocks message)))

(defun roles-of (session)
  "The role of every message SESSION derives, in order."
  (map 'list #'message-role (session-derive-messages session)))

(defun surface-seqs (session)
  "SESSION's surface nodes, oldest first, as a list."
  (coerce (surface-manager-nodes (session-surface session)) 'list))

(defun system-message-with-content (content text)
  "One system message carrying CONTENT, attributed to the module under test.

TEXT is the spelling the original passes to `createSystemMessage' before it
replaces the content, and is what the single-text-block check would read."
  (let ((message (encode-message (create-system-message text +owned-source+))))
    (setf (getf message :content) content)
    message))

;;; ---------------------------------------------------------------------------
;;; The head node
;;; ---------------------------------------------------------------------------

(test projection-returns-typed-commits-and-takes-a-typed-input
  (let* ((ctx (store-ctx))
         (session (prompt-session ctx "system-prompt-typed"))
         (projection (make-system-prompt-projection session))
         (commit (first (system-prompt-projection-project
                         projection "v1" +replacing+))))
    (is (typep commit 'system-prompt-commit))
    (is (eq :system (message-role (system-prompt-commit-message commit))))
    (is (eq :append (system-prompt-commit-surface-op commit)))
    (is (null (system-prompt-commit-source-event-seqs commit)))
    (is (typep +replacing+ 'system-prompt-decision-input))
    (is (null (system-prompt-decision-input-in-history +replacing+)))
    (is (null (system-prompt-decision-input-starts-series +replacing+)))))

(test clears-multiblock-and-nontext-system-nodes-rather-than-treating-them-as-dormant
  ;; A surviving node is compared by its text, so a node whose content is several
  ;; blocks, or one block that is not text, has no text to compare and is cleared
  ;; rather than left in place as if it were dormant.
  (let* ((ctx (store-ctx))
         (session (prompt-session ctx "system-prompt-multiblock")))
    (session-append session :system/message
                    (list :turn 1 :step 1
                          :message (system-message-with-content
                                    (vector (list :type :text :text "old ")
                                            (list :type :text :text "instructions"))
                                    "old"))
                    :surface-op :append)
    (append-user-message session "hello")
    (session-append session :system/message
                    (list :turn 1 :step 1
                          :message (system-message-with-content
                                    (vector (list :type :reasoning :text "retained content"))
                                    "tail"))
                    :surface-op :append)
    (let ((projection (make-system-prompt-projection session)))
      (dolist (update (system-prompt-projection-project projection "" +continuing+))
        (commit-prompt session 2 update))
      (is (same '(:user) (roles-of session)))
      (is (null (system-prompt-projection-project projection "" +continuing+))))))

(test appends-the-first-rendered-prompt-skips-an-unchanged-one-and-replaces-the-retained-node-on-change
  (let* ((ctx (store-ctx))
         (session (prompt-session ctx "system-prompt-fresh"))
         (projection (make-system-prompt-projection session))
         (first (first (system-prompt-projection-project projection "v1" +replacing+))))
    (is (same '(:surface-op :append) (commit-intent first)))
    (is (eq :system (message-role (system-prompt-commit-message first))))
    (is (same (list :kind :system-prompt) (message-source (system-prompt-commit-message first))))
    (let ((head (commit-prompt session 1 first)))
      (append-user-message session "hello")
      (is (null (first (system-prompt-projection-project projection "v1" +replacing+))))
      (let* ((second (first (system-prompt-projection-project projection "v2" +replacing+)))
             (replaced (commit-prompt session 2 second)))
        (is (same (replace-of (event-seq head)) (commit-intent second)))
        (is (eql (event-seq replaced) (first (surface-seqs session))))
        (is (null (first (system-prompt-projection-project projection "v2" +replacing+))))
        ;; An emptied prompt keeps the head node with empty content, which projects
        ;; to no wire message at all.
        (let ((emptied (first (system-prompt-projection-project projection "" +replacing+))))
          (is (zerop (length (content-of emptied))))
          (commit-prompt session 3 emptied)
          (is (same '(:user) (roles-of session)))
          (is (null (first (system-prompt-projection-project projection "" +replacing+))))
          (is (eq :replace
                  (getf (system-prompt-commit-surface-op
                         (first (system-prompt-projection-project
                                 projection "v3" +replacing+)))
                        :op))))))))

(test reserves-an-empty-head-before-user-history-and-replaces-it-when-a-prompt-appears
  (let* ((ctx (store-ctx))
         (session (prompt-session ctx "system-prompt-empty-head"))
         (projection (make-system-prompt-projection session))
         (first (first (system-prompt-projection-project projection "" +replacing+))))
    (is (same '(:surface-op :append) (commit-intent first)))
    (is (zerop (length (content-of first))))
    (let* ((head (session-append session :system/message
                                 (list :turn 1 :step 1 :message (system-prompt-commit-message first))
                                 :surface-op (system-prompt-commit-surface-op first)))
           (user (append-user-message session "hello")))
      (is (same (list (event-seq head) (event-seq user)) (surface-seqs session)))
      (is (same '(:user) (roles-of session)))
      (is (null (system-prompt-projection-project projection "" +replacing+)))
      (let* ((next (first (system-prompt-projection-project
                           projection "Follow this guidance." +replacing+)))
             (replacement (commit-prompt session 2 next)))
        (is (same (replace-of (event-seq head)) (commit-intent next)))
        (is (same (list (event-seq replacement) (event-seq user)) (surface-seqs session)))
        (is (same (list (encode-message (system-prompt-commit-message next)) (event-data user))
                  (coerce (session-derive-messages session) 'list)))))))

(test reads-the-surviving-system-node-from-the-log-including-one-restored-as-no-prompt
  (let* ((ctx (store-ctx))
         (session (prompt-session ctx "system-prompt-replay"))
         (stale (session-append session :system/message
                                (list :turn 1 :step 1
                                      :message (encode-message
                                                (create-system-message "stale" +owned-source+)))
                                :surface-op :append)))
    (append-user-message session "hello")
    (let* ((stale-seq (event-seq stale))
           (current (session-append session :system/message
                                    (list :turn 2 :step 1
                                          :message (encode-message
                                                    (create-system-message "current" +owned-source+)))
                                    :surface-op (make-replace-surface-op stale-seq stale-seq)
                                    :source-event-seqs (vector stale-seq)))
           (projection (make-system-prompt-projection session)))
      (is (null (first (system-prompt-projection-project projection "current" +replacing+))))
      (is (same (replace-of (event-seq current))
                (commit-intent
                 (first (system-prompt-projection-project
                         projection "next" +replacing+))))))
    ;; A node restored as "no prompt" is a node like any other: it is still the
    ;; node a later prompt replaces.
    (let* ((empty-session (prompt-session ctx "system-prompt-empty-replay"))
           (empty (session-append empty-session :system/message
                                  (list :turn 1 :step 1
                                        :message (encode-message
                                                  (create-system-message "" +owned-source+)))
                                  :surface-op :append)))
      (append-user-message empty-session "hello")
      (let ((empty-projection (make-system-prompt-projection empty-session)))
        (is (null (first (system-prompt-projection-project empty-projection "" +replacing+))))
        (is (same (replace-of (event-seq empty))
                  (commit-intent
                   (first (system-prompt-projection-project
                           empty-projection "now present" +replacing+)))))))))

(test appends-again-after-a-replacement-shadowed-a-system-node-that-was-not-the-head
  (let* ((ctx (store-ctx))
         (session (prompt-session ctx "system-prompt-shadowed"))
         (projection (make-system-prompt-projection session)))
    (append-user-message session "before any prompt")
    (let* ((late (first (system-prompt-projection-project projection "late prompt" +replacing+)))
           (node (progn (is (same '(:surface-op :append) (commit-intent late)))
                        (commit-prompt session 1 late))))
      ;; The prompt sits after the user message, so it is not the head node.
      (is (= 1 (position (event-seq node) (surface-seqs session))))
      (is (null (first (system-prompt-projection-project projection "late prompt" +replacing+))))
      ;; A compaction summary replaces it, and a shadowed node is no longer read,
      ;; so the prompt must be appended again rather than replaced in place.
      (let ((node-seq (event-seq node)))
        (session-append session :user/message (user-text "summary" :plugin "test-compaction")
                        :surface-op (make-replace-surface-op node-seq node-seq)
                        :source-event-seqs (vector node-seq)))
      (is (same '(:surface-op :append)
                (commit-intent
                 (first (system-prompt-projection-project
                         projection "late prompt" +replacing+))))))))

;;; ---------------------------------------------------------------------------
;;; The continuing series
;;; ---------------------------------------------------------------------------

(test appends-a-changed-prompt-after-cached-history-on-an-in-history-route-while-the-series-continues
  (let* ((ctx (store-ctx))
         (session (prompt-session ctx "system-prompt-in-history"))
         (projection (make-system-prompt-projection session))
         (head (commit-prompt session 1 (first (system-prompt-projection-project
                                                projection "v1" +continuing+)))))
    (append-user-message session "hello")
    (is (null (system-prompt-projection-project projection "v1" +continuing+)))
    (let* ((update (first (system-prompt-projection-project projection "v2" +continuing+)))
           (appended (commit-prompt session 2 update)))
      (is (same '(:surface-op :append) (commit-intent update)))
      (is (= 3 (length (surface-seqs session))))
      (is (eql (event-seq appended) (third (surface-seqs session))))
      (is (same '(:system :user :system) (roles-of session)))
      (is (null (system-prompt-projection-project projection "v2" +continuing+)))
      ;; The effective prompt is the latest surviving node: a further change
      ;; compares against that one and not against the head.
      (append-user-message session "more")
      (let ((third-update (first (system-prompt-projection-project
                                  projection "v3" +continuing+))))
        (is (same '(:surface-op :append) (commit-intent third-update)))
        (commit-prompt session 3 third-update)
        (is (same '(("v1") ("v2") ("v3")) (system-texts session)))
        (is (eql (event-seq head) (first (surface-seqs session))))))))

(test re-baselines-node-0-and-empties-later-active-nodes-at-a-series-start
  (let* ((ctx (store-ctx))
         (session (prompt-session ctx "system-prompt-series-start"))
         (projection (make-system-prompt-projection session))
         (head (commit-prompt session 1 (first (system-prompt-projection-project
                                                projection "v1" +continuing+)))))
    (append-user-message session "hello")
    ;; A new series already costs the cache, so the change folds into node 0.
    (let* ((rebased (first (system-prompt-projection-project projection "v2" +new-series+)))
           (new-head (commit-prompt session 2 rebased)))
      (is (same (replace-of (event-seq head)) (commit-intent rebased)))
      (is (eql (event-seq new-head) (first (surface-seqs session))))
      (append-user-message session "again")
      (let* ((later (commit-prompt session 3 (first (system-prompt-projection-project
                                                     projection "v3" +continuing+))))
             (updates (system-prompt-projection-project projection "v4" +new-series+)))
        (is (same (list (replace-of (event-seq later)) (replace-of (event-seq new-head)))
                  (mapcar (lambda (update) (commit-intent update)) updates)))
        (dolist (update updates) (commit-prompt session 4 update))
        (is (same '(("v4")) (system-texts session)))
        (is (null (system-prompt-projection-project projection "v4" +continuing+)))))))

(test empties-all-active-nodes-when-clearing-an-in-history-prompt
  (let* ((ctx (store-ctx))
         (session (prompt-session ctx "system-prompt-in-history-clear"))
         (projection (make-system-prompt-projection session)))
    (commit-prompt session 1 (first (system-prompt-projection-project
                                     projection "v1" +continuing+)))
    (append-user-message session "hello")
    (let* ((update (commit-prompt session 2 (first (system-prompt-projection-project
                                                    projection "v2" +continuing+))))
           (cleared (system-prompt-projection-project projection "" +continuing+)))
      ;; Every active node is emptied, newest first, so the head is done last.
      (is (= 2 (length cleared)))
      (is (same (replace-of (event-seq update)) (commit-intent (first cleared))))
      (dolist (empty cleared)
        (is (zerop (length (content-of empty))))
        (commit-prompt session 3 empty))
      (is (same '(:user) (roles-of session)))
      (is (null (system-prompt-projection-project projection "" +continuing+)))
      (is (same (list (list (list :type :text :text "v3")))
                (mapcar #'content-of
                        (system-prompt-projection-project projection "v3" +replacing+)))))))
