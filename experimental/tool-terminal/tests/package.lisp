;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.tool-terminal/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.experimental.tool-terminal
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
                #:resolve-terminal-tools-config
                #:terminal-tools-config-enable-run-in-background
                #:terminal-tools-config-max-result-bytes)
  (:import-from #:eikonal.harness.terminal.terminal
                #:+terminals-service-name+
                #:terminal-kill
                #:terminal-list
                #:terminal-read
                #:terminal-signal
                #:terminal-spawn
                #:terminal-start-send)
  (:import-from #:eikonal.harness.experimental.tool-terminal
                #:register-terminal-tools
                #:terminal-tool-builders
                #:%terminal-send-tool)
  (:export #:run-tests #:tool-terminal-suite))
