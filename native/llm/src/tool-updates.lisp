;;;; tool-updates.lisp --- one route's developer-message and declaration projection
;;;;
;;;; Port of `projectToolUpdates' in `packages/llm/llm/src/content.ts': the
;;;; provider declarations and the filtered history one request carries, given the
;;;; route's tool-update mode and the immutable history folded from committed
;;;; headers and developer messages.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The history and updates are keyword plists
;;;;     A `ToolHistory' is `(:TOOLS VECTOR :UPDATES VECTOR)' and an update is
;;;;     `(:MESSAGE-ID … :ADDITIONS VECTOR)'; a developer-message block is
;;;;     `(:type :tool-addition :tool-name "…")' or `(:type :tool-removal …)'.
;;;;   The modes are keywords
;;;;     `ToolUpdate' is `:IN-HISTORY' or `:ADDITION-ONLY', so the switch is a CASE
;;;;     over closed tags rather than a string comparison.
;;;;   Identity of the messages list is preserved
;;;;     `projectedMessages === messages' is `(EQ)' here, and a changed list is a
;;;;     fresh vector of the same message objects except where a content filter
;;;;     replaces one.

(in-package #:eikonal.harness.native.llm)

(defun %tool-name (tool)
  (getf tool :name))

(defun %tool-deferred-p (tool)
  (not (null (getf tool :defer-loading))))

(defun %without-defer-loading (tool)
  "TOOL with its `:DEFER-LOADING' member removed."
  (loop for (key value) on tool by #'cddr
        unless (eq key :defer-loading)
          append (list key value)))

(defun %without-developer-messages (messages)
  "MESSAGES without its developer entries, answering the same vector when none is one."
  (let ((retained (remove-if (lambda (message) (eq (message-role message) :developer))
                             (coerce messages 'list))))
    (if (= (length retained) (length messages))
        messages
        (coerce retained 'vector))))

(defun %message-with-content (message content)
  "MESSAGE with its `:CONTENT' member replaced by CONTENT.

A plist cannot hold the same key twice without the first winning on read, so the
replacement rewrites the entry rather than appending one."
  (loop for (key value) on message by #'cddr
        if (eq key :content)
          append (list :content content)
        else
          append (list key value)))

(defun %tool-declarations (tools mode history)
  "The declarations one route offers, by name, in history order then addition order."
  (let ((declarations '()))
    (dolist (tool (coerce (getf history :tools) 'list))
      (pushnew (cons (%tool-name tool) tool) declarations
               :key #'car :test #'equal))
    (dolist (update (coerce (getf history :updates) 'list))
      (dolist (tool (coerce (getf update :additions) 'list))
        (unless (assoc (%tool-name tool) declarations :test #'equal)
          ;; Later additions activate these definitions at their recorded position.
          (push (cons (%tool-name tool) (append tool (list :defer-loading t)))
                declarations))))
    (setf declarations (nreverse declarations))
    (if (eq mode :addition-only)
        ;; Without removal support, the declaration list must omit inactive tools.
        (let ((active (loop for tool across (or tools #()) collect (%tool-name tool))))
          (remove-if-not (lambda (entry) (member (car entry) active :test #'equal))
                         declarations))
        declarations)))

(defun %project-with-history (messages tools tool-update history)
  "The projection when a folded history is available and complete for these messages."
  (let* ((developer-ids (loop for message across messages
                              when (eq (message-role message) :developer)
                                collect (message-id message)))
         (update-ids (loop for update across (getf history :updates)
                           collect (getf update :message-id))))
    (if (some (lambda (id) (not (member id developer-ids :test #'equal))) update-ids)
        ;; An auxiliary prefix may omit updates needed to activate historical declarations.
        (list :messages (%without-developer-messages messages) :tools tools)
        (let* ((declarations (%tool-declarations tools tool-update history))
               (offered (loop for tool across (getf history :tools)
                              unless (%tool-deferred-p tool)
                                collect (%tool-name tool) into names
                              finally (return names)))
               (projected '())
               (changed nil))
          (dolist (message (coerce messages 'list))
            (if (not (eq (message-role message) :developer))
                (push message projected)
                ;; Earlier declaration series do not govern the current tool set.
                (when (member (message-id message) update-ids :test #'equal)
                  (let* ((content (message-content message))
                         (kept (loop for block across content
                                     when (case (getf block :type)
                                            (:tool-addition
                                             ;; Only declared tools not already available
                                             ;; need activation.
                                             (when (and (assoc (getf block :tool-name)
                                                               declarations :test #'equal)
                                                        (not (member (getf block :tool-name)
                                                                     offered :test #'equal)))
                                               (push (getf block :tool-name) offered)
                                               t))
                                            (:tool-removal
                                             ;; Addition-only routes cannot deactivate a tool
                                             ;; through history.
                                             (when (eq tool-update :in-history)
                                               (when (member (getf block :tool-name)
                                                             offered :test #'equal)
                                                 (setf offered
                                                       (remove (getf block :tool-name)
                                                               offered :test #'equal))
                                                 t)))
                                            (t t))
                                       collect block)))
                    (cond
                      ((null kept) (setf changed t))
                      ((= (length kept) (length content))
                       (push message projected))
                      (t (setf changed t)
                         (push (%message-with-content message (coerce kept 'vector))
                               projected)))))))
          (setf projected (nreverse projected))
          (list :messages (if changed (coerce projected 'vector) messages)
                :tools (coerce (mapcar #'cdr declarations) 'vector))))))

(defun project-tool-updates (messages tools tool-update &optional history)
  "Construct provider declarations from session-folded history without changing logged active tools.

MESSAGES is the complete request input (or a prefix an auxiliary call selected),
TOOLS the currently active schemas, TOOL-UPDATE the resolved route's mode
(`:IN-HISTORY', `:ADDITION-ONLY', or NIL when the route supports none), and
HISTORY the immutable state folded from committed headers and developer messages.

Answers `(:MESSAGES … :TOOLS …)'.  Unsupported routes and incomplete history use
the current declarations and no developer updates, and explicitly deferred
baseline tools become available only after their first retained addition."
  (cond
    ((null tool-update)
     ;; Unsupported routes need immediately available tools and no update messages.
     (let ((immediate (if (and tools (some #'%tool-deferred-p (coerce tools 'list)))
                          (coerce (mapcar #'%without-defer-loading (coerce tools 'list)) 'vector)
                          tools)))
       (list :messages (%without-developer-messages messages)
             :tools immediate)))
    ((null history)
     ;; Current schemas alone cannot resolve definitions referenced by past updates.
     (list :messages (%without-developer-messages messages) :tools tools))
    (t (%project-with-history messages tools tool-update history))))
