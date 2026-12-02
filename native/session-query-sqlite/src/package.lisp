;;;; package.lisp --- package definition
;;;;
;;;; One package for the whole module.  SESSION-QUERY-SQLITE-ERROR, the launcher
;;;; key, the page limits, the reserved highlight markers, and the SQLite ceilings
;;;; are authored here; the closed availability vocabulary is
;;;; EIKONAL.HARNESS.UTIL.CLOSED-SET's.  The module has no Cordis plugin and no
;;;; service, so it uses only CL.

(defpackage #:eikonal.harness.native.session-query-sqlite
  (:use #:cl)
  (:export
   #:+session-query-sqlite-path-key+
   #:+default-limit+
   #:+max-limit+
   #:+snippet-chars+
   #:+fts-highlight-start+
   #:+fts-highlight-end+
   #:+sqlite-max-page-limit+
   #:+sqlite-portable-variable-limit+
   #:+sqlite-fts5-outer-predicate-limit+
   #:session-query-sqlite-error
   #:session-query-sqlite-error-code
   #:session-query-sqlite-error-message
   #:assert-portable-binding-count
   #:assert-fts5-outer-predicate-count
   #:quote-fts-data
   #:sanitize-fts-text
   #:normalize-limit
   #:materialize-cursor
   #:add-list
   #:add-nullable-list
   #:add-range
   #:build-session-where
   #:build-event-where
   #:normalize-marked-text
   #:make-snippet
   #:normalize-query))
