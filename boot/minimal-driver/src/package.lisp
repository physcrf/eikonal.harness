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

(defpackage #:dsh.boot.minimal-driver
  (:use #:cl)
  (:import-from #:dsh.llm.llm
                #:content-block-arguments
                #:content-block-content
                #:content-block-error-p
                #:content-block-name
                #:content-block-text
                #:content-block-type
                #:create-user-message
                #:message-content
                #:message-role)
  (:import-from #:dsh.core.session
                #:session-derive-messages)
  (:import-from #:dsh.core.agent
                #:agent-followup
                #:agent-session)
  (:import-from #:dsh.core.agent-loop
                #:+agent-loop-service-name+
                #:agent-loop-create)
  (:export
   ;; index.lisp --- the driver entry points
   #:start #:stop #:main #:parse-options
   ;; terminal.lisp --- the interactive entry
   #:repl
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
