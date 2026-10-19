;;;; bridge-turn.lisp --- the prompt and turn half of the bridge
;;;;
;;;; Port of the `agent/pre-step' listener in
;;;; `packages/experimental/claude-code-mods/src/index.ts' and the three helpers it
;;;; uses: which claimed messages are the human's prompt, how a rewritten prompt
;;;; text is placed, and what a `prompt.submit' answer may change.  The tool half
;;;; (`tools/execute') rewrites a policy decision and is not ported here.
;;;;
;;;; Differences from the original:
;;;;   Messages and blocks are read through BLOCK-FIELD
;;;;     A durable message is a plist with keyword keys; a rendered block may be a
;;;;     wire object.  BLOCK-FIELD (HOST-OPS.LISP) reads both spellings.
;;;;   The prompt text is one function call
;;;;     `textOf(block)' joins a message's text blocks; here TEXT-OF does, and
;;;;     BRIDGE-TURN-OPS takes it as an argument so a case can observe the joins.
;;;;   The turn start is raised on the first step of a turn
;;;;     STARTED-TURNS keeps one list per session, as the original's `Set<number>'
;;;;     does, so a multi-step turn raises `turn.start' once.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defun %with-member (plist key value)
  "PLIST with KEY bound to VALUE, an existing entry rewritten in place.

Appending a second pair would leave GETF reading the first one."
  (loop for (name item) on plist by #'cddr
        if (eq name key)
          append (list name value)
        else
          append (list name item)))

(defun prompt-messages (claimed)
  "The human's own messages among CLAIMED: the prompt a hook sees and may rewrite."
  (remove-if-not (lambda (message)
                   (eq (getf (getf message :source) :kind) :user))
                 claimed))

(defun rewrite-prompt-text (prompt text)
  "PROMPT with its text replaced by TEXT: the first text block carries it.

Every non-text block stays where it was, and other text blocks go.  A prompt with
no text block, such as an image alone, gains the text after its blocks."
  (let ((placed nil)
        (rewritten '()))
    (dolist (message (coerce prompt 'list))
      (let* ((content (getf message :content))
             (has-text (loop for block across content
                             thereis (equal (block-field block "type") "text"))))
        (if (not has-text)
            (push message rewritten)
            (let ((kept '()))
              (loop for block across content
                    do (if (not (equal (block-field block "type") "text"))
                           (push block kept)
                           (unless placed
                             (setf placed t)
                             (push (list :type :text :text text) kept))))
              (push (%with-member message :content (coerce (nreverse kept) 'vector))
                    rewritten)))))
    (setf rewritten (nreverse rewritten))
    (let ((first (first rewritten)))
      (cond
        (placed rewritten)
        ((zerop (length text)) rewritten)
        ((null first) rewritten)
        (t (cons (%with-member
                  first :content
                  (concatenate 'vector (getf first :content)
                               (vector (list :type :text :text text))))
                 (rest rewritten)))))))

(defun append-prompt-context (prompt lines)
  "PROMPT with LINES as text blocks appended to its last message."
  (let ((prompt (coerce prompt 'list)))
    (if (null prompt)
        prompt
        (let* ((last (car (last prompt)))
               (blocks (map 'vector (lambda (line) (list :type :text :text line)) lines)))
          (append (butlast prompt)
                  (list (%with-member
                         last :content
                         (concatenate 'vector (getf last :content) blocks))))))))

(defun accept-prompt-submit (result original)
  "Keep only the fields of RESULT a hook may set, each with its declared type.

Answers `(:drop REASON)' when the prompt is dropped, or `(:text TEXT
[:context LINES])'."
  (let ((drop (json-object-field result "drop")))
    (if (stringp drop)
        (list :drop drop)
        (let* ((context (json-object-field result "context"))
               (lines (if (vectorp context)
                          (remove-if-not #'stringp (coerce context 'list))
                          '()))
               (text (json-object-field result "text")))
          (append (list :text (if (stringp text) text original))
                  (when lines (list :context lines)))))))

(defstruct (bridge-turn-state (:constructor make-bridge-turn-state))
  "The turns whose first step has been seen, one list per session id."
  (started (make-hash-table :test #'equal)))

(defun bridge-turn-ops (engine state &key (text-of #'text-of))
  "The `agent/pre-step' listener, as a function of the waterfall payload and next.

Answers the downstream decision, with the prompt rewritten in place when a hook
changed its text or attached context."
  (lambda (payload next)
    (let* ((agent (getf payload :agent))
           (messages (getf payload :messages))
           (turn (getf payload :turn))
           (signal (getf payload :signal))
           (session-id (and agent (agent-id agent)))
           (started (and session-id
                         (or (gethash session-id (bridge-turn-state-started state))
                             (setf (gethash session-id (bridge-turn-state-started state))
                                   '()))))
           (first (and started (not (member turn started))))
           (binding (and agent (list :agent agent))))
      (when first (setf (gethash session-id (bridge-turn-state-started state))
                        (cons turn started)))
      (let* ((prompt (coerce (prompt-messages messages) 'list))
             (text (with-output-to-string (out)
                     (dolist (message prompt)
                       (write-string (funcall text-of (getf message :content)) out))))
             (submitted (list :text text)))
        ;; A batch of injected context alone is not a prompt.
        (when prompt
          (setf submitted
                (accept-prompt-submit
                 (engine-raise engine "prompt.submit"
                               (list "text" text
                                     "wait" nil
                                     "origin" (list "kind" "composer"))
                               (lambda (input)
                                 (let ((context (json-object-field input "context")))
                                   (append (list "text" (json-object-field input "text"))
                                           (when context (list "context" context)))))
                               :binding binding :signal signal)
                 text))
          (when (getf submitted :drop)
            (return-from bridge-turn-ops (list :kind :reject))))
        (when first
          (engine-raise engine "turn.start"
                        (list "text" (getf submitted :text)
                              "turnId" (princ-to-string turn))
                        (lambda (input) (list "turnId" (json-object-field input "turnId")))
                        :binding binding :signal signal))
        (let ((downstream (funcall next)))
          (if (or (not (eq (getf downstream :kind) :enter))
                  (zerop (length messages)))
              downstream
              (let ((context (getf submitted :context)))
                (if (and (equal (getf submitted :text) text) (null context))
                    downstream
                    (let* ((edited (if (equal (getf submitted :text) text)
                                       prompt
                                       (rewrite-prompt-text prompt (getf submitted :text))))
                           (edited (if context
                                       (append-prompt-context edited context)
                                       edited))
                           (rewritten (make-hash-table :test #'eq)))
                      (loop for original in prompt
                            for replacement in edited
                            do (setf (gethash original rewritten) replacement))
                      (%with-member
                       downstream :messages
                       (map 'vector
                            (lambda (message)
                              (gethash message rewritten message))
                            (getf downstream :messages))))))))))))
