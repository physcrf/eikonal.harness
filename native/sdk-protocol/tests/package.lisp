;;;; package.lisp --- package definition for the test suite
;;;;
;;;; A case drives two real endpoints over a crossed pipe pair, so it observes
;;;; frames as bytes rather than through a mock: the same object graph a
;;;; subprocess backend builds around a child's stdio.

(defpackage #:eikonal.harness.native.sdk-protocol/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.sdk-protocol
                #:json-rpc-line-transport
                #:json-rpc-line-transport-close
                #:json-rpc-line-transport-closed-p
                #:json-rpc-line-transport-flush
                #:json-rpc-line-transport-input
                #:json-rpc-line-transport-notify
                #:json-rpc-line-transport-on-notification
                #:json-rpc-line-transport-on-request
                #:json-rpc-line-transport-output
                #:json-rpc-line-transport-request
                #:json-rpc-line-transport-start
                #:json-rpc-line-transport-started-p
                #:json-rpc-response-error
                #:json-rpc-response-error-code
                #:json-rpc-response-error-data
                #:json-rpc-response-error-message
                #:json-rpc-transport-error
                #:json-rpc-transport-error-code
                #:json-rpc-transport-error-message
                #:make-json-rpc-line-transport)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-parse)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
