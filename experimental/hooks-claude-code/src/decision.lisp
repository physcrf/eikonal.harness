;;;; decision.lisp --- mapping a merged hook outcome onto a decision
;;;;
;;;; Port of the decision halves of the listeners in
;;;; `packages/experimental/hooks-claude-code/src/index.ts': which PreToolDecision,
;;;; PostToolDecision, pre-step decision, or steering message a merged outcome
;;;; produces.  The listeners themselves need this port's tool and agent
;;;; interception surfaces; these functions are the part that decides.
;;;;
;;;; Differences from the original:
;;;;   Decisions are plists
;;;;     `(:kind :deny :reason …)' is the shape this port's tool waterfalls already
;;;;     use, so a composition hands the answer straight to the next listener.
;;;;   The downstream decision is an argument
;;;;     The original calls `next()` itself; here the caller has already awaited the
;;;;     downstream decision and passes it in, so this module stays pure and the
;;;;     waterfall's own ordering stays where it belongs.
;;;;   Context messages are built here
;;;;     `CONTEXT-SOURCE' is stamped on every injected message, as the original
;;;;     stamps its own producer source.

(in-package #:eikonal.harness.experimental.hooks-claude-code)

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

(defun prepend-context (message downstream-messages)
  "MESSAGE followed by DOWNSTREAM-MESSAGES, keeping the downstream list's shape."
  (append (list message) (coerce downstream-messages 'list)))

(defun pre-step-decision (merged downstream)
  "The pre-step decision a UserPromptSubmit outcome produces.

A deny rejects the prompt.  Context alone is not a veto: it rides on a downstream
enter decision, so a later listener may still rewrite or reject."
  (if (eq (merged-decision merged) :deny)
      (list :kind :reject)
      (let ((context (context-message merged)))
        (if (or (null context) (not (eq (getf downstream :kind) :enter)))
            downstream
            (append (list :kind :enter)
                    ;; The prompt's own messages come first; the context rides
                    ;; after them, as the original appends it.
                    (list :messages
                          (coerce (append (coerce (getf downstream :messages) 'list)
                                          (list context))
                                  'vector))
                    (loop for (key value) on downstream by #'cddr
                          unless (member key '(:kind :messages))
                            append (list key value)))))))

(defun pre-tool-decision (merged downstream)
  "The tool decision a PreToolUse outcome produces.

A deny forbids the call with its reason (or a generic one); an ask requests
confirmation with the reason when stated; otherwise the downstream answer stands."
  (case (merged-decision merged)
    (:deny (list :kind :deny
                 :reason (or (merged-reason merged) "blocked by PreToolUse hook")))
    (:ask (append (list :kind :ask)
                  (when (merged-reason merged)
                    (list :reason (merged-reason merged)))))
    (t downstream)))

(defun post-tool-decision (merged downstream)
  "The post-execute decision a PostToolUse outcome produces.

A deny blocks with its reason and carries the context; otherwise the downstream
decision stands, with our context folded in front of any it already carries."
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
       (append (list :kind (getf downstream :kind))
               (list :additional-contexts
                     (coerce (prepend-context context (getf downstream :additional-contexts))
                             'vector))
               (loop for (key value) on downstream by #'cddr
                     unless (member key '(:kind :additional-contexts))
                       append (list key value)))))))

(defun stop-steering-text (merged)
  "The steering text a blocking Stop outcome forces, or NIL when it does not block."
  (when (eq (merged-decision merged) :deny)
    (or (merged-reason merged) "continue: blocked by Stop hook")))
