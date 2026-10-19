;;;; suite.lisp --- budgets, quoting, and page sizes

(in-package #:eikonal.harness.session-query.session-query-sqlite/tests)

(def-suite sqlite-index-suite :description "The SQLite session-search index's query rules.")

(in-suite sqlite-index-suite)

(defun code-of (thunk)
  "The session-search failure code THUNK signalled, or NIL."
  (eikonal.harness.util.test-support:code-of thunk #'session-query-sqlite-error-code))

;;; ---------------------------------------------------------------------------
;;; The budgets
;;;

(test the-portable-binding-budget
  (is (null (assert-portable-binding-count 10)))
  (is (null (assert-portable-binding-count +sqlite-portable-variable-limit+)))
  (is (equal "SESSION_QUERY_INVALID_FILTER"
             (code-of (lambda () (assert-portable-binding-count
                                  (1+ +sqlite-portable-variable-limit+)))))))

(test the-fts5-outer-predicate-budget
  (is (null (assert-fts5-outer-predicate-count +sqlite-fts5-outer-predicate-limit+)))
  (is (equal "SESSION_QUERY_INVALID_FILTER"
             (code-of (lambda () (assert-fts5-outer-predicate-count
                                  (1+ +sqlite-fts5-outer-predicate-limit+)))))))

;;; ---------------------------------------------------------------------------
;;; FTS5 text
;;;

(test a-phrase-quotes-its-own-quotes
  (is (equal "\"hello world\"" (quote-fts-data "hello world")))
  ;; A quote inside the query is doubled, so the phrase does not end early.
  (is (equal "\"a\"\"b\"" (quote-fts-data "a\"b"))))

(test sanitization-removes-nul-and-the-highlight-markers
  (let ((text (concatenate 'string "a" (string (code-char 0)) "b"
                           +fts-highlight-start+ "c" +fts-highlight-end+ "d")))
    (is (equal (format nil "a~ab~ac~ad" (code-char #xFFFD) (code-char #xFFFD) (code-char #xFFFD))
               (sanitize-fts-text text))))
  ;; Text without a collision is untouched.
  (is (equal "plain" (sanitize-fts-text "plain"))))

;;; ---------------------------------------------------------------------------
;;; Page sizes and cursors
;;;

(test a-limit-is-a-page-size
  (let ((limits (list :default +default-limit+ :max +max-limit+)))
    (is (= 20 (normalize-limit nil limits)))
    (is (= 5 (normalize-limit 5 limits)))
    (is (= 100 (normalize-limit 100 limits)))
    ;; Below one, above the maximum, and a non-integer are refused.
    (is (equal "SESSION_QUERY_INVALID_LIMIT" (code-of (lambda () (normalize-limit 0 limits)))))
    (is (equal "SESSION_QUERY_INVALID_LIMIT" (code-of (lambda () (normalize-limit 101 limits)))))
    (is (equal "SESSION_QUERY_INVALID_LIMIT" (code-of (lambda () (normalize-limit 1.5 limits)))))))

(test the-limit-is-capped-by-sqlites-own-ceiling
  ;; A deployment may claim a maximum above what SQLite can address; the smaller one wins.
  (let ((limits (list :default 1 :max (* 2 +sqlite-max-page-limit+))))
    (is (equal "SESSION_QUERY_INVALID_LIMIT"
               (code-of (lambda () (normalize-limit (1+ +sqlite-max-page-limit+) limits)))))
    (is (= +sqlite-max-page-limit+ (normalize-limit +sqlite-max-page-limit+ limits)))))

(test a-cursor-is-opaque-text
  (is (null (materialize-cursor nil)))
  (is (equal "abc" (materialize-cursor "abc")))
  (is (equal "SESSION_QUERY_INVALID_CURSOR" (code-of (lambda () (materialize-cursor 42))))))

(eikonal.harness.util.test-support:define-test-runner run-tests sqlite-index-suite "Harness SQLite index Common Lisp port")
