;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.lsp.lsp
  (:use #:cl)
  (:export
   #:lsp-error
   #:lsp-error-code
   #:lsp-error-message
   #:+lsp-error-codes+
   #:final-extension
   #:normalize-extension
   #:extension-shape-p
   #:lsp-provider
   #:make-lsp-provider
   #:lsp-registry
   #:make-lsp-registry
   #:lsp-register-provider
   #:lsp-provider-ids
   #:lsp-route
   #:lsp-query-route))
