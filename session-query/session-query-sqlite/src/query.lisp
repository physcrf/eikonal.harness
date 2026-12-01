;;;; query.lisp --- the search index's limits and text handling
;;;;
;;;; Port of the provider-independent half of
;;;; `packages/session-query/session-query-sqlite/src/query.ts': the two budget assertions that keep
;;;; a request inside SQLite's portable variable limit and FTS5's outer-predicate budget, the phrase
;;;; quoting that makes caller text inert data, the sanitizer that keeps the highlight markers out of
;;;; documents, and the page-size and cursor rules.
;;;;
;;;; Differences from the original:
;;;;   A violation is a condition
;;;;     `SESSION-QUERY-SQLITE-ERROR' carries the code the service reports
;;;;     (`SESSION_QUERY_INVALID_FILTER`, `_LIMIT`, `_CURSOR').
;;;;   The limits are arguments
;;;;     A backend instance's configured default and maximum page sizes are passed in, as the
;;;;     original's `QueryLimits' does.

(in-package #:eikonal.harness.session-query.session-query-sqlite)

(define-condition session-query-sqlite-error (error)
  ((code :initarg :code :reader session-query-sqlite-error-code)
   (message-text :initarg :message-text :reader session-query-sqlite-error-message))
  (:report (lambda (condition stream)
             (write-string (session-query-sqlite-error-message condition) stream))))

(defun %fail (code format-control &rest arguments)
  (error 'session-query-sqlite-error :code code
         :message-text (apply #'format nil format-control arguments)))

(alexandria:define-constant +session-query-sqlite-path-key+ "launcherSessionQueryPath"
  :test #'equalp
  :documentation "The launcher configuration key naming the index file.")

(alexandria:define-constant +default-limit+ 20
  :test #'equalp
  :documentation "The page size a request gets when it names none.")

(alexandria:define-constant +max-limit+ 100
  :test #'equalp
  :documentation "The largest page a deployment accepts.")

(alexandria:define-constant +snippet-chars+ 240
  :test #'equalp
  :documentation "The longest excerpt a search result carries.")

(defparameter +fts-highlight-start+ (string (code-char #xFDD0))
  "The reserved noncharacter FTS5 `highlight()' marks a match's start with.

It is a noncharacter because no document may legitimately contain one, which is what makes a
collision detectable rather than silent.")

(defparameter +fts-highlight-end+ (string (code-char #xFDD1))
  "The reserved noncharacter FTS5 `highlight()' marks a match's end with.")

(defparameter +sqlite-max-page-limit+ (- (expt 2 53) 2)
  "The largest page offset SQLite can address with a safe integer.")

(alexandria:define-constant +sqlite-portable-variable-limit+ 32766
  :test #'equalp
  :documentation "The binding count every SQLite build accepts.")

(alexandria:define-constant +sqlite-fts5-outer-predicate-limit+ 14
  :test #'equalp
  :documentation "The outer predicates FTS5's planner budget allows.")

(defun assert-portable-binding-count (count)
  "Refuse COUNT bindings beyond SQLite's portable ceiling.

The limit is the *portable* one, not the compiling build's: a request built here may run against a
system SQLite with the smaller ceiling, and discovering that at execution time would report a filter
bug as an index failure."
  (when (> count +sqlite-portable-variable-limit+)
    (%fail "SESSION_QUERY_INVALID_FILTER"
           "session-search request exceeds SQLite's portable ~a-variable limit; reduce filter values"
           +sqlite-portable-variable-limit+))
  nil)

(defun assert-fts5-outer-predicate-count (count)
  "Refuse COUNT outer predicates beyond the FTS5 planner budget."
  (when (> count +sqlite-fts5-outer-predicate-limit+)
    (%fail "SESSION_QUERY_INVALID_FILTER"
           "session-search request exceeds the supported SQLite FTS5 outer-predicate budget of ~a; reduce filters"
           +sqlite-fts5-outer-predicate-limit+))
  nil)

(defun quote-fts-data (query)
  "QUERY as one FTS5 phrase, so its syntax stays inert data.

A doubled quote is FTS5's own escape; without it a query holding a quote would end the phrase and
let the rest of the caller's text become syntax."
  (format nil "\"~a\""
          (with-output-to-string (out)
            (loop for character across query
                  do (when (char= character #\")
                       ;; FTS5 escapes a quote inside a phrase by doubling it.
                       (write-char #\" out))
                     (write-char character out)))))

(defun sanitize-fts-text (text)
  "TEXT with NUL and the highlight markers replaced by U+FFFD.

The markers are reserved noncharacters: leaving a document's own copy in place would make the
highlight parser report a match that is not there, so the collision is mapped to the replacement
character before the text reaches FTS5."
  (let ((replacement (string (code-char #xFFFD))))
    (flet ((replace-all (needle haystack)
             (with-output-to-string (out)
               (loop with start = 0
                     for position = (search needle haystack :start2 start)
                     while position
                     do (write-string haystack out :start start :end position)
                        (write-string replacement out)
                        (setf start (+ position (length needle)))
                     finally (write-string haystack out :start start)))))
      (replace-all (string (code-char 0))
                   (replace-all +fts-highlight-end+
                                (replace-all +fts-highlight-start+ text))))))

(defun normalize-limit (limit limits)
  "LIMIT normalized against LIMITS, refusing a page size outside 1..min(max, SQLite's ceiling).

LIMITS is `(:default N :max N)'.  A stated limit must be an integer in range; an absent one takes the
default, which is not range-checked because a deployment's own configuration supplied it."
  (let* ((value (or limit (getf limits :default)))
         (maximum (min (getf limits :max) +sqlite-max-page-limit+)))
    (unless (and (integerp value) (<= 1 value maximum))
      (%fail "SESSION_QUERY_INVALID_LIMIT"
             "session-search limit must be an integer between 1 and ~a" maximum))
    value))

(defun materialize-cursor (cursor)
  "CURSOR validated as opaque text, or NIL when it is absent.

A cursor is the provider's own token; this layer only insists that it is text, so a caller cannot
pass an object whose meaning the provider would have to guess."
  (cond
    ((null cursor) nil)
    ((stringp cursor) cursor)
    (t (%fail "SESSION_QUERY_INVALID_CURSOR" "session-search cursor must be text"))))
