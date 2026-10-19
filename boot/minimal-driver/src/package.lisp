;;;; package.lisp --- package definition
;;;;
;;;; The system name and the package name are the same dotted string, as they are
;;;; for every other system in this port.
;;;;
;;;; The plugin packages the tree names are reached through their own symbols in
;;;; TREE.LISP, so nothing from them is imported here.  What is imported is the
;;;; small vocabulary the server and the driver read: the message and session
;;;; readers one turn's answer is derived from, and the agent operations that
;;;; create and drive it.
;;;;
;;;; SBCL's POSIX layer is loaded here rather than assumed: SERVER.LISP puts the
;;;; listener's descriptor in non-blocking mode through it.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.boot.minimal-driver
  (:use #:cl)
  (:import-from #:eikonal.harness.llm.llm
                #:content-block-arguments
                #:content-block-name
                #:content-block-text
                #:content-block-type
                #:create-user-message
                #:message-content
                #:message-role)
  (:import-from #:eikonal.harness.core.session
                #:session-derive-messages)
  (:import-from #:eikonal.harness.core.agent
                #:agent-ctx
                #:agent-followup
                #:agent-session)
  (:import-from #:eikonal.harness.core.agent-loop
                #:+agent-loop-service-name+
                #:agent-loop-create)
  (:export
   ;; index.lisp --- the driver entry points
   #:start #:stop #:main #:parse-options
   ;; terminal.lisp --- the interactive entry
   #:repl
   ;; deployment.lisp --- the embedding surface, for a co-resident host
   ;;
   ;; These are exported for the in-process case: a UI living in the same image
   ;; (an editor, a notebook) owns the tree and drives turns directly instead of
   ;; speaking the socket protocol, whose shape exists for a host in another
   ;; process.  A host needs the whole lifecycle — resolve the configuration,
   ;; boot and dispose the tree, create or resume an agent, run a turn, read the
   ;; transcript — so all of it is public.  The internal callers (the terminal
   ;; and the server) use the same functions.
   #:normalize-agent-preset
   #:+agent-preset-keys+
   #:agent-preset-key-p
   #:resolve-config
   #:boot-tree
   #:dispose-tree
   #:create-agent
   #:resume-agent
   #:run-turn
   #:turn-transcript
   ;; server.lisp --- the socket a host drives
   #:jsonrpc-server
   #:jsonrpc-server-p
   #:server-port
   #:server-ctx
   #:server-config
   #:server-stop
   #:server-failure
   ;; errors.lisp --- the refusals this module authors itself
   #:minimal-driver-error
   #:minimal-driver-error-code
   #:driver-config-error
   #:driver-config-error-name
   #:unknown-method-error
   #:unknown-method-error-method
   #:invalid-params-error
   #:invalid-params-error-method
   #:invalid-params-error-detail
   #:server-stopped-error))
