;;;; bridge-tool.lisp --- the `tool.call' half of the bridge
;;;;
;;;; Port of the `tools/execute' listener in
;;;; `packages/experimental/claude-code-mods/src/index.ts': a mod sees every tool
;;;; call whose name its hooks select, and may answer it instead of the tool, deny
;;;; it, or mark the tool's own result as failed.
;;;;
;;;; Differences from the original:
;;;;   The result-replacement map and the post-execute listener are not ported
;;;;     The original lets a hook replace a built-in result's text and installs it
;;;;     in post-execute, so the durable copy carries the replacement.  That needs
;;;;     the tool execution token and a durable-rewrite contract this batch does
;;;;     not carry; what is here is the answer itself: deny, failed, or answered.
;;;;   The listener is a function
;;;;     INSTALL-MODS-TOOL-BRIDGE registers it; MODS-TOOL-LISTENER builds it, so a
;;;;     case can drive one call without a running tool pipeline.
;;;;   A reroute is refused
;;;;     A hook that changes the tool name is refused through `validate-next', as
;;;;     the original refuses it, because the logged call runs the tool it named.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defun %tool-call-input (exec aliases)
  "EXEC's arguments as the `tool.call' event input."
  (let ((agent (getf exec :agent)))
    (append (copy-list (or (getf exec :arguments) '()))
            (list "tool" (tool-alias-to-mod aliases (getf exec :name))
                  "tool_use_id" (getf exec :call-id))
            (when agent (list "agentId" (agent-id agent))))))

(defun %mod-result (text is-error)
  "A tool result the model sees as TEXT, failed when IS-ERROR."
  (append (list :is-error (and is-error t)
                :content (vector (list :type :text :text text)))
          (when is-error (list :error (list :message text)))))

(defun %answer-text (answer)
  "The text a `tool.call' answer carries, rendered as a string."
  (let ((result (json-object-field answer "result")))
    (if (stringp result)
        result
        (or (ignore-errors (json-stringify result)) ""))))

(defun %agrees-with-beneath-p (beneath answer)
  "Whether the hook's answer is exactly the tool's own result."
  (and (equal (json-object-field (tool-call-result-of (getf beneath :content)
                                                     (getf beneath :is-error))
                                 "result")
              (%answer-text answer))
       (eq (getf beneath :is-error)
           (and (eq (json-object-field answer "isError") t) t))))

(defun %validate-tool-rewrite (aliases tool-name rewritten hook)
  "Refuse a hook that rerouted the logged call."
  (declare (ignore hook))
  (let ((rerouted (json-object-field rewritten "tool")))
    (when (and (stringp rerouted)
               (not (equal rerouted (tool-alias-to-mod aliases tool-name))))
      (error 'rewrite-refused-error
             :message (format nil "rerouted the call from ~a to ~a; the logged call runs the tool it named"
                              (tool-alias-to-mod aliases tool-name) rerouted)))))

(defun make-tool-replacements ()
  "The token-to-text map a built-in result's replacement is carried in."
  (make-hash-table :test #'eq))

(defun mods-tool-listener (engine aliases &optional (replacements (make-tool-replacements)))
  "The `tools/execute' listener that raises `tool.call' through ENGINE.

REPLACEMENTS carries a hook's text for a built-in result whose own text differed:
the tool's result stays the pipeline's outcome, and POST-EXECUTE installs the text."
  (lambda (exec next)
    (if (null (hook-registry-select (mods-engine-registry engine) "tool.call"))
        (funcall next)
        (let* ((tool-name (getf exec :name))
               (beneath nil)
               (answer
                 (engine-raise
                  engine "tool.call" (%tool-call-input exec aliases)
                  (lambda (value)
                    (declare (ignore value))
                    (setf beneath (funcall next))
                    (tool-call-result-of (getf beneath :content) (getf beneath :is-error)))
                  :binding (and (getf exec :agent) (list :agent (getf exec :agent)))
                  :signal (getf exec :signal)
                  :validate-next (lambda (rewritten hook)
                                   (%validate-tool-rewrite aliases tool-name rewritten hook)))))
          (let ((deny (json-object-field answer "deny")))
            (if (stringp deny)
                ;; A denied call never runs the tool beneath it.
                (%mod-result (format nil "Error: ~a" deny) t)
                (let ((text (%answer-text answer))
                      (failed (eq (json-object-field answer "isError") t)))
                  (cond
                    ((and beneath (%agrees-with-beneath-p beneath answer)) beneath)
                    ;; A failure the hook marked on a success becomes the failure;
                    ;; any other different answer replaces the text durably.
                    (failed (%mod-result text t))
                    (beneath
                     (setf (gethash (getf exec :token) replacements) text)
                     beneath)
                    (t (%mod-result text nil))))))))))


(defun mods-post-execute-listener (replacements)
  "The `tools/post-execute' listener that installs a hook's replacement text.

Answers the downstream decision with the replacement as its content; a downstream
block stays authoritative, exactly as the original's does."
  (lambda (exec result next)
    (let ((replacement (gethash (getf exec :token) replacements)))
      (if (null replacement)
          (funcall next)
          (let ((downstream (funcall next)))
            (if (eq (getf downstream :kind) :block)
                downstream
                (append (list :kind :accept
                              :content (vector (list :type :text :text replacement)))
                        (when (getf downstream :additional-contexts)
                          (list :additional-contexts (getf downstream :additional-contexts))))))))))

(defun mods-result-listener (replacements)
  "The `tools/result' listener that drops a replacement whose call is over."
  (lambda (exec)
    (remhash (getf exec :token) replacements)
    nil))

(defun install-mods-tool-bridge (engine ctx aliases &optional (replacements (make-tool-replacements)))
  "Install the `tool.call' half of the bridge on CTX, answering the three disposers."
  (list (cordis:context-on ctx 'tools/execute
                           (mods-tool-listener engine aliases replacements))
        (cordis:context-on ctx 'tools/post-execute
                           (mods-post-execute-listener replacements))
        (cordis:context-on ctx 'tools/result
                           (mods-result-listener replacements))))
