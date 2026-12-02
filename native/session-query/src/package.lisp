;;;; package.lisp --- package definition
;;;;
;;;; One package for the whole module.  The condition family SESSION-QUERY-ERROR,
;;;; the clause-kind and value tables, the three service defaults, the closed
;;;; error taxonomy, and the cursor helper are authored here; the session
;;;; vocabulary this module folds is EIKONAL.HARNESS.NATIVE.SESSION's.  The module
;;;; has no Cordis plugin and no service, so it uses only CL.

(defpackage #:eikonal.harness.native.session-query
  (:use #:cl)
  (:export
   #:session-query-error
   #:session-query-error-message
   #:session-query-error-code
   #:compile-session-text-filter
   #:materialize-session-result-filters
   #:materialize-session-event-result-filters
   #:filter-session-results
   #:filter-session-event-documents
   #:+session-filter-kinds+
   #:+event-filter-kinds+
   #:+availability-values+
   #:+surface-values+
   #:extract-session-event-text
   #:+session-query-read-window-max+
   #:+session-query-default-persisted-read-concurrency+
   #:+session-query-default-prepared-session-cache-size+
   #:session-search-cursor
   #:+session-query-error-codes+
   #:surface-by-seq
   #:classify-surface
   #:build-session-event-records
   #:build-session-event-search-documents
   #:session-record-less-p
   #:merge-corpus
   #:ordered-projection-results
   #:session-not-found
   #:assert-session-headers-compatible))
