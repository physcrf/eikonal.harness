;;;; package.lisp --- the dev-image debug policy's vocabulary

(defpackage #:eikonal.harness.util.debug-policy
  (:use #:cl)
  (:export
   #:*debug-policy*
   #:*debug-slynk-port*
   #:*debug-policy-installed-p*
   #:+debug-environment-variable+
   #:debug-policy-enabled-p
   #:debug-policy-action
   #:debug-policy-dispatch
   #:install-debug-policy
   #:uninstall-debug-policy
   #:maybe-start-slynk))
