;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.acp.acp
  (:use #:cl)
  (:export
   #:acp-content-error
   #:acp-content-error-message
   #:turn-end->stop-reason
   #:+stop-reasons+
   #:admit-acp-prompt
   #:resource-link-text))
