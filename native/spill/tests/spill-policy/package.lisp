;;;; package.lisp --- test package definition
;;;;
;;;; The cases reach the ported module through its exports.  The plugin cases
;;;; mount the native service through the native host, so they also name the
;;;; registry the source injected, the spill seam's store and save generic, and
;;;; the session constructor the fake agent's session comes from.

(defpackage #:eikonal.harness.native.spill-policy/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.spill-policy
                #:make-spill-policy-service
                #:make-spill-policy-config
                #:retain-content
                #:retained-content-head
                #:retained-content-tail
                #:retained-content-omitted-bytes
                #:retained-content-omitted-images
                #:text-block-p
                #:image-block-p
                #:retainable-block-p
                #:format-spill-notice
                #:has-spill-notice
                #:spill-retention-failed
                #:spill-retention-failed-cause
                #:spill-retention-failed-tool-name
                #:spill-retention-failed-call-id
                #:retry-retention
                #:use-inline-content)
  (:import-from #:eikonal.harness.native.spill
                #:+spill-store-service-name+
                #:spill-store
                #:save-text)
  (:import-from #:eikonal.harness.native.session
                #:session-create)
  (:import-from #:eikonal.harness.native.agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+)
  (:export #:run-tests #:spill-policy-suite))
