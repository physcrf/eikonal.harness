;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package with three source files: `transport.ts' carries
;;;; the newline-delimited JSON-RPC endpoint, `types.ts' the named wire shapes
;;;; both ends speak, and `index.ts' re-exports the two.  A Common Lisp package
;;;; has no subpath exports, so everything is exported from here.
;;;;
;;;; `types.ts' is types only, and nothing in this port reads one of its shapes
;;;; yet: the transport works on generic JSON, and the named request/result and
;;;; notification shapes belong to the two wire ends — the runtime server (not
;;;; ported: it is the harness itself exposed as a server) and the SDK clients
;;;; (not ported).  The vocabulary lands with the first ported consumer; the
;;;; subagent backends that once read it were retired on 2026-11-07, so the shapes
;;;; stay recorded in this module's README-equivalent, the file header above, and
;;;; a reader knows what the transport is for and why its named types have no
;;;; counterparts yet.
;;;;
;;;;   one request pair        ("initialize" (:cwd … :provider … :model …
;;;;                            [:reasoning-effort …] [:max-tokens …])
;;;;                            (:server-info (:name … :version …)))
;;;;                           ("session/prompt" (:session-id … :content-blocks …)
;;;;                            (:message-id …))
;;;;                           ("shutdown" +EMPTY-OBJECT+ +EMPTY-OBJECT+)
;;;;   one notification        ("session.event" (:session-id … :event …))
;;;;                           ("session.status" (:session-id … :status :idle|:running))
;;;;                           ("subagent.started" (:parent-session-id … :child-session-id …))
;;;;                           ("subagent.finished" (:provider … :agent-id …
;;;;                            :parent-session-id … :child-session-id …
;;;;                            :status :ok|:error :stop-reason … [:last-assistant-message …]))
;;;;   the server identity     "deepseek-harness-sdk-runtime", the wire-stable name

(defpackage #:eikonal.harness.native.sdk-protocol
  (:use #:cl)
  (:import-from #:eikonal.harness.native.jobs
                #:job-completion-await
                #:job-completion-fail
                #:job-completion-settle
                #:make-job-completion)
  (:import-from #:eikonal.harness.util.crypto
                #:random-uuid)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-object-p
                #:json-parse
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-listen
                #:abort-signal-reason)
  (:export
   ;; transport.ts: the endpoint and its peer surface
   #:json-rpc-line-transport
   #:make-json-rpc-line-transport
   #:json-rpc-line-transport-input
   #:json-rpc-line-transport-output
   #:json-rpc-line-transport-started-p
   #:json-rpc-line-transport-closed-p
   #:json-rpc-line-transport-start
   #:json-rpc-line-transport-close
   #:json-rpc-line-transport-on-request
   #:json-rpc-line-transport-on-notification
   #:json-rpc-line-transport-request
   #:json-rpc-line-transport-notify
   #:json-rpc-line-transport-flush
   #:json-rpc-line-transport-join

   ;; transport.ts: the failures it authors
   #:json-rpc-response-error
   #:json-rpc-response-error-code
   #:json-rpc-response-error-data
   #:json-rpc-response-error-message
   #:json-rpc-transport-error
   #:json-rpc-transport-error-code
   #:json-rpc-transport-error-message))
