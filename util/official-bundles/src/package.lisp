;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.util.official-bundles
  (:use #:cl)
  (:export #:+default-profile-bundles+
           #:+optional-bundles+
           #:+profile-templates+
           #:+on-demand-bundles+
           #:+official-on-demand-catalog+
           #:official-bundle-catalog
           #:official-bundle-entry
           #:official-bundle-p))
