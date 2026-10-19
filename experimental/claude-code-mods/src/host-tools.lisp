;;;; host-tools.lisp --- the `tool.*' ops over the tool registry
;;;;
;;;; Port of the `tool.register'/`tool.call'/`tool.list' ops of `createHostOps'
;;;; in `packages/experimental/claude-code-mods/src/host-ops.ts'.  A mod can list
;;;; what the model sees, call one of those tools itself, and register a tool
;;;; whose answer comes from its own `tool.call' hook.
;;;;
;;;; Differences from the original:
;;;;   The registry and the aliases are arguments
;;;;     `ctx.get('tools')' and the alias table are resolved once by the caller.
;;;;   A tool a mod registers answers the same refusal the original does
;;;;     Its body signals `"<mod> registered <name> but no tool.call hook answered
;;;;     it; add on('tool.call', { tool: … }, hook)"', which is what a registration
;;;;     without a matching hook observes.
;;;;   `tool.call' does not route through the mod chain itself
;;;;     The original records the call's origin so the pipeline raises `tool.call'
;;;;     from that mod; here the bridge that raises it owns that bookkeeping, and
;;;;     this op is the registry execution alone.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defparameter +registered-tool-name-pattern+
  '("^[A-Za-z0-9_-]{1,64}$")
  "Claude Code's tool-name grammar for `$.tool.register'.")

(defun %tool-arguments (input)
  "INPUT's remaining members once `tool' and the two bookkeeping keys are removed."
  (loop for (key value) on input by #'cddr
        unless (member key '("tool" "tool_use_id" "agentId") :test #'equal)
          append (list key value)))

(defun %tool-call-id ()
  (format nil "mod-~a" (eikonal.harness.util.crypto:random-uuid)))

(defun host-tool-ops (registry aliases &key (mod-context nil))
  "The `tool.*' handlers over REGISTRY, as a function of the op name.

ALIASES maps a harness tool name to the name a mod calls it by and back.
MOD-CONTEXT is the context a registered tool is owned by — the mod's own, which the
engine's caller supplies; NIL registers nothing and makes `tool.register' refuse."
  (lambda (op)
    (cond
      ((equal op "tool.list")
       (lambda (input context)
         (declare (ignore input))
         (let ((agent (getf (getf context :binding) :agent)))
           (coerce
            (map 'list (lambda (schema)
                         (list "name" (tool-alias-to-mod aliases (getf schema :name))
                               "description" (getf schema :description)))
                 (tool-runtime-schemas registry
                                       (and agent (eikonal.harness.core.scope:scope-of (agent-ctx agent)))))
            'vector))))
      ((equal op "tool.call")
       (lambda (input context)
         (let* ((tool (json-object-field input "tool"))
                (agent (getf (getf context :binding) :agent))
                (result
                  (tool-runtime-execute
                   registry
                   (append (list :call-id (%tool-call-id)
                                 :name (tool-alias-to-harness aliases tool)
                                 :arguments (%tool-arguments input)
                                 ;; The registry requires a caller-owned signal;
                                 ;; an event without one gets a fresh un-aborted one.
                                 :signal (or (getf context :signal) (make-abort-signal)))
                           (when agent (list :agent agent))))))
           (tool-call-result-of (getf result :content) (getf result :is-error)))))
      ((equal op "tool.register")
       (lambda (input context)
         (declare (ignore context))
         (unless mod-context
           (error "$.tool.register needs the registering mod's context"))
         (let ((name (json-object-field input "name"))
               (description (json-object-field input "description"))
               (schema (or (json-object-field input "inputSchema")
                           (list "type" "object" "properties" '()))))
           (unless (and (stringp name) (plusp (length name))
                        (ppcre:scan (first +registered-tool-name-pattern+) name))
             (error "tool ~s refused: tool names are letters, digits, \"_\" and \"-\", up to 64 characters"
                    name))
           (unless (and (stringp description) (plusp (length description)))
             (error "$.tool.register description must be a non-empty string"))
           (let ((full-name (mod-tool-name (getf mod-context :name) name)))
             (list :tool full-name
                   :schema schema
                   :disposer
                   (tool-runtime-register
                    registry mod-context
                    (define-tool
                      (list :name full-name
                            :description description
                            :parameters schema
                            :output (list :schema (list "type" "string")
                                          :render (lambda (args value)
                                                    (declare (ignore args))
                                                    (vector (list :type :text :text value))))
                            :execute (lambda (args exec)
                                       (declare (ignore args exec))
                                       (error "~a registered ~a but no tool.call hook answered it; add on('tool.call', { tool: '~a' }, hook)"
                                              (getf mod-context :name) full-name full-name))))))))))
      (t nil))))
