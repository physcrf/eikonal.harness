;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose
;;;; `src/render.ts' renders bounded acknowledgements and `src/index.ts' defines
;;;; the six tools, their configuration, and the prompt guidance.
;;;;
;;;; The native service protocol is USEd because TOOL-TERMINAL-SERVICE is a
;;;; DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are specializations.
;;;; The terminals seam, the working-directory seam, the prompt registry, and the
;;;; tool registry are imported rather than used: this module is a consumer of
;;;; each, and no body resolves one through a context.

(defpackage #:eikonal.harness.native.tool-terminal
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.util.output-retention
                #:make-text-retainer
                #:text-retainer-push
                #:text-retainer-finish
                #:retained-text-text)
  (:import-from #:eikonal.harness.util.crypto
                #:string-to-octets)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p)
  (:import-from #:eikonal.harness.native.terminal
                #:+terminals-service-name+
                #:terminal-kill
                #:terminal-list
                #:terminal-read
                #:terminal-read-result-line-begin
                #:terminal-read-result-line-end
                #:terminal-read-result-text
                #:terminal-read-result-total-lines
                #:terminal-read-result-truncated
                #:terminal-send-operation-done
                #:terminal-send-result-session-status
                #:terminal-send-result-truncated
                #:terminal-send-result-viewport
                #:terminal-send-result-wait-reason
                #:terminal-session-snapshot-name
                #:terminal-session-snapshot-pid
                #:terminal-session-snapshot-session-id
                #:terminal-session-snapshot-status
                #:terminal-session-snapshot-type
                #:terminal-signal
                #:terminal-signal-result-delivered
                #:terminal-signal-result-target-pgid
                #:terminal-spawn
                #:terminal-spawn-result-motd
                #:terminal-start-send)
  (:import-from #:eikonal.harness.native.working-directory
                #:+working-directory-service-name+
                #:working-directory-service-ensure)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-get-section-order
                #:system-prompt-section)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:execution-agent
                #:execution-signal
                #:tool-runtime-register)
  (:export
   #:+truncated-marker+
   #:byte-length
   #:retain-text
   #:bound-terminal-text
   #:render-spawn
   #:render-send
   #:render-send-read
   #:render-read
   #:render-list
   #:+default-max-result-bytes+
   #:+min-max-result-bytes+
   #:+terminal-prompt-text+
   #:terminal-tools-config
   #:make-terminal-tools-config
   #:terminal-tools-config-enable-run-in-background
   #:terminal-tools-config-max-result-bytes
   #:resolve-terminal-tools-config
   #:terminal-tool-builders
   #:register-terminal-tools

   ;; the native service and its constructor arguments
   #:tool-terminal-service
   #:make-tool-terminal-service
   #:tool-terminal-service-context
   #:tool-terminal-service-terminals
   #:tool-terminal-service-tools
   #:tool-terminal-service-system-prompt
   #:tool-terminal-service-working-directory
   #:tool-terminal-service-configuration
   #:tool-terminal-service-disposers))
