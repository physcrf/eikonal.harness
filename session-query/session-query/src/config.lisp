;;;; config.lisp --- the service's defaults and its identity helpers
;;;;
;;;; Port of the constants in `packages/session-query/session-query/src/config.ts' and the
;;;; one function in `cursor.ts'.  Both are small and both are the part of the service a
;;;; caller reasons about before it runs a query: how wide a window may be, how much work
;;;; one read may start, and what a cursor value is (an opaque token the provider owns).

(in-package #:eikonal.harness.session-query.session-query)

(alexandria:define-constant +session-query-read-window-max+ 50
  :test #'equalp
  :documentation "Default maximum `before'/'after' raw-event window.")

(alexandria:define-constant +session-query-default-persisted-read-concurrency+ 4
  :test #'equalp
  :documentation "Default maximum concurrent persisted-log reads in one batch read.")

(alexandria:define-constant +session-query-default-prepared-session-cache-size+ 5
  :test #'equalp
  :documentation "Default number of cold prepared-session observations retained for reuse.")

(alexandria:define-constant +session-query-error-codes+ '("SESSION_QUERY_ABORTED" "SESSION_QUERY_CORRUPT_SESSION"
    "SESSION_QUERY_EVENT_NOT_FOUND" "SESSION_QUERY_INDEX_FAILED"
    "SESSION_QUERY_INVALID_CONFIG" "SESSION_QUERY_INVALID_CURSOR"
    "SESSION_QUERY_INVALID_FILTER" "SESSION_QUERY_INVALID_LIMIT"
    "SESSION_QUERY_INVALID_QUERY" "SESSION_QUERY_INVALID_LINEAGE"
    "SESSION_QUERY_INVALID_SURFACE" "SESSION_QUERY_INVALID_WINDOW"
    "SESSION_QUERY_PERSISTENCE_FAILED" "SESSION_QUERY_SEARCH_DISABLED"
    "SESSION_QUERY_SESSION_NOT_FOUND" "SESSION_QUERY_STALE_CURSOR"
    "SESSION_QUERY_SOURCE_CONFLICT")
  :test #'equalp
  :documentation "Every code a session-query failure may carry.

A closed taxonomy: a caller routes on it, so a code that is not here is a porting gap, not
a new failure.")

(defun session-search-cursor (value)
  "VALUE as an opaque search continuation token.

The brand in the original is a typing device with no runtime effect, so this is the
identity function; it exists so a provider states in one place that a cursor value is
opaque and only the provider that issued it may read it."
  value)
