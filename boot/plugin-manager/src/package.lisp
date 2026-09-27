;;;; package.lisp --- package definition
;;;;
;;;; The system name and the package name are the same dotted string, as they are
;;;; for every other system in this port, and the directory mirrors the upstream
;;;; path `packages/boot/plugin-manager`.

(defpackage #:dsh.boot.plugin-manager
  (:use #:cl)
  (:export
   ;; the localizable management rejection
   #:management-failure #:management-failure-code #:management-code
   ;; reading an install spec
   #:invalid-install-spec-error
   #:invalid-install-spec-error-spec #:invalid-install-spec-error-reason
   ;; errors.lisp --- the refusals this module authors itself
   #:plugin-manager-error #:plugin-manager-error-code
   #:patch-layer-shape-error #:patch-layer-shape-error-file
   #:parse-install-spec
   ;; classifying a failed package run
   #:install-failure-kind #:classify-install-failure
   ;; the profile patch layer
   #:write-plugin-enabled
   ;; package arguments
   #:anchor-path-spec))
