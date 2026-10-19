;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.session-query.session-query-sqlite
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
