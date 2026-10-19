;;;; decision.lisp --- mapping a merged hook outcome onto a Codex decision
;;;;
;;;; Port of the decision halves of the listeners in
;;;; `packages/experimental/hooks-codex/src/index.ts': Codex supports reject but
;;;; not ask or a prompt rewrite, blocks a tool with feedback, and steers a turn
;;;; that a blocking Stop hook keeps alive.
;;;;
;;;; Differences from the original:
;;;;   Decisions are plists
;;;;     `(:kind :deny :reason …)' is the shape this port's waterfalls use.
;;;;   The downstream decision is an argument
;;;;     The caller awaits `next()' itself and passes the answer in, keeping this
;;;;     module pure.
;;;;   Context messages are built here
;;;;     `CONTEXT-SOURCE' is stamped on every injected message.
;;;;   Attempted continuations are not capped
;;;;     Codex itself cannot say whether a `stop_hook_active' continuation already
;;;;     happened; the original notes the same loop-guard gap, so a Stop hook must
;;;;     self-limit.

(in-package #:eikonal.harness.experimental.hooks-codex)

(defun context-message (merged)
  "A user message carrying MERGED's additional context, or NIL when it has none."
  (let ((contexts (merged-additional-context merged)))
    (when contexts
      (list :role :user
            :source (list :kind +context-source+)
            :content (coerce (mapcar (lambda (text)
                                       (list :type :text :text text))
                                     contexts)
                             'vector)))))

(defun pre-step-decision (merged downstream)
  "The pre-step decision a UserPromptSubmit outcome produces.

A deny rejects the prompt; Codex supports no rewrite or ask.  Context alone is not
a veto: it is appended after a downstream enter decision's own messages."
  (if (eq (merged-decision merged) :deny)
      (list :kind :reject)
      (let ((context (context-message merged)))
        (if (or (null context) (not (eq (getf downstream :kind) :enter)))
            downstream
            (append (list :kind :enter
                          :messages
                          (coerce (append (coerce (getf downstream :messages) 'list)
                                          (list context))
                                  'vector))
                    (loop for (key value) on downstream by #'cddr
                          unless (member key '(:kind :messages))
                            append (list key value)))))))

(defun pre-tool-decision (merged downstream)
  "The tool decision a PreToolUse outcome produces: a deny, or the downstream one.

Codex honors no `ask' and no `allow'; anything but a denial delegates."
  (if (eq (merged-decision merged) :deny)
      (list :kind :deny
            :reason (or (merged-reason merged) "blocked by PreToolUse hook"))
      downstream))

(defun post-tool-decision (merged downstream)
  "The post-execute decision a PostToolUse outcome produces.

A deny blocks with feedback and carries the context.  Otherwise the downstream
decision stands with our context **prepended**, which is Codex's order."
  (let ((context (context-message merged)))
    (cond
      ((eq (merged-decision merged) :deny)
       (append (list :kind :block
                     :feedback (vector (list :type :text
                                             :text (or (merged-reason merged)
                                                       "blocked by PostToolUse hook"))))
               (when context
                 (list :additional-contexts (vector context)))))
      ((null context) downstream)
      (t
       (append (list :kind (getf downstream :kind)
                     :additional-contexts
                     (coerce (append (list context)
                                     (coerce (getf downstream :additional-contexts) 'list))
                             'vector))
               (loop for (key value) on downstream by #'cddr
                     unless (member key '(:kind :additional-contexts))
                       append (list key value)))))))

(defun stop-steering-text (merged)
  "The steering text a blocking Stop outcome forces, or NIL when it does not block."
  (when (eq (merged-decision merged) :deny)
    (or (merged-reason merged) "continue: blocked by Stop hook")))
