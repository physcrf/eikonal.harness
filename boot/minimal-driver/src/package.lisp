;;;; package.lisp --- package definition for the minimal profile's process host
;;;;
;;;; This package owns only the host's own vocabulary: the socket accessors and
;;;; the three wire refusals.  The profile (BOOT/MINIMAL) and the turn API
;;;; (BOOT/TURN) are imported because this host calls them, but they are not
;;;; re-exported: a caller that needs the profile or a turn imports the owning
;;;; package, not this one.
;;;;
;;;; SBCL's POSIX layer is loaded here rather than assumed: SERVER.LISP puts the
;;;; listener's descriptor in non-blocking mode through it.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.boot.minimal-driver
  (:use #:cl)
  (:import-from #:eikonal.harness.boot.minimal
                #:resolve-config
                #:boot-tree
                #:dispose-tree
                #:minimal-driver-error
                #:driver-config-error
                #:ensure-minimal-config
                #:minimal-config-workspace
                #:minimal-config-port
                #:minimal-config-provider
                #:minimal-config-model)
  (:import-from #:eikonal.harness.boot.turn
                #:create-agent
                #:run-turn
                #:turn-transcript
                #:session-answer)
  (:import-from #:eikonal.harness.core.session
                #:session-derive-messages)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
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
   ;; errors.lisp --- the wire refusals
   #:unknown-method-error
   #:unknown-method-error-method
   #:invalid-params-error
   #:invalid-params-error-method
   #:invalid-params-error-detail
   #:server-stopped-error))
