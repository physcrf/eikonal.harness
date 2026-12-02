;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.tool-terminal
  (:use #:cl)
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
  (:import-from #:eikonal.harness.terminal.terminal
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
   #:tool-terminal)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-signal))
