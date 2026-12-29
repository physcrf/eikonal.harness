;;;; package.lisp --- package definition
;;;;
;;;; The driver names plugins by the registry name each one registers, so it
;;;; depends on the native host (which mounts the data file) and on the home
;;;; paths and crypto utilities its configuration needs.

(defpackage #:eikonal.harness.boot.standard-driver
  (:use #:cl)
  (:import-from #:eikonal.harness.util.home-paths
                #:resolve-dsh-home
                #:join-path)
  (:import-from #:eikonal.harness.util.debug-policy
                #:install-debug-policy)
  (:import-from #:eikonal.harness.native.config
                #:defconfig
                #:config-type-error
                #:config-schema-fields
                #:config-field-name
                #:config-option)
  (:import-from #:eikonal.harness.native.host
                #:defharness
                #:+log-error+
                #:+log-info+
                #:+log-warn+
                #:+log-debug+)
  (:import-from #:eikonal.harness.native.metrics
                #:attach-session-metrics)
  ;; The isolate map names services by their registered symbols, not by the
  ;; strings the YAML writes: `(context-isolate-label ctx name)' matches by
  ;; EQ on the symbol the provider used.  Importing the constants is what makes
  ;; the group's realm statement name the same symbol the plugin provides.
  (:import-from #:eikonal.harness.native.plan-mode
                #:+plan-mode-service-name+)
  (:import-from #:eikonal.harness.native.compaction
                #:+compaction-service-name+)
  (:import-from #:eikonal.harness.native.compaction-tool-result-pruner
                #:+tool-result-pruner-service-name+)
  (:export
   ;; the tree
   #:host-rows
   #:agent-rows
   #:preset-rows
   #:defpreset
   #:tree-rows
   #:flatten-rows
   #:tree-row-count
   #:+omitted-host-rows+
   #:+omitted-agent-rows+
   #:+host-face-ids+
   #:+agent-face-ids+
   #:+plan-mode-section+
   ;; the deployment
   #:+bin-name+
   #:resolve-config
   #:write-tree-file
   #:read-tree-file
   #:boot-tree
   #:dispose-tree
   #:preset-mount-trees
   #:audit-tree
   ;; the entry points
   #:start
   #:default-recovery-policy
   #:stop
   #:report
   #:main))
