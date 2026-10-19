;;;; snippet.lisp --- excerpts and query normalization

(in-package #:eikonal.harness.session-query.session-query-sqlite/tests)

(in-suite sqlite-index-suite)

(defun marked (before match after)
  (concatenate 'string before +fts-highlight-start+ match +fts-highlight-end+ after))

;;; ---------------------------------------------------------------------------
;;; Normalizing marked text
;;;

(test markers-are-removed-and-whitespace-collapses
  (let ((normalized (normalize-marked-text (marked "a  b" "hit" (format nil "c~%~%d ")))))
    ;; A marker is not a separator: the match keeps its place in the text.
    (is (equal "a bhitc d" (getf normalized :text)))
    (is (= 3 (getf normalized :match-start))))
  ;; No marker means the match starts at zero, and a document inside the budget is untouched.
  (is (= 0 (getf (normalize-marked-text "plain") :match-start))))

;;; ---------------------------------------------------------------------------
;;; Snippets
;;;

(test a-short-document-is-returned-whole
  (is (equal "the answer" (make-snippet (marked "" "the answer" "") 240))))

(test a-long-document-is-windowed-around-the-match
  (let* ((before (make-string 100 :initial-element #\a))
         (after (make-string 100 :initial-element #\b))
         (snippet (make-snippet (marked before "MATCH" after) 40)))
    ;; Both sides were cut, so both carry an ellipsis.
    (is (eql 0 (search "…" snippet)))
    (is (search "MATCH" snippet))
    ;; The whole excerpt is at most the budget.
    (is (<= (length snippet) 40))))

(test a-match-near-the-end-slides-the-window-left
  (let* ((before (make-string 500 :initial-element #\x))
         (snippet (make-snippet (marked before "TAIL" "") 20)))
    ;; The window had to move so the match stays visible, and nothing follows it.
    (is (equal "TAIL" (subseq snippet (- (length snippet) 4))))
    (is (<= (length snippet) 20))))

(test the-smallest-snippet-is-an-ellipsis
  (is (equal "…" (make-snippet (marked "aaaa" "b" "cccc") 1))))

;;; ---------------------------------------------------------------------------
;;; Queries
;;;

(test a-query-is-trimmed-collapsed-and-sanitized
  (is (equal "find me" (normalize-query "  find   me  ")))
  ;; The reserved markers become replacement characters, so a fingerprint cannot hide them.
  (is (equal (format nil "a~ab" (code-char #xFFFD))
             (normalize-query (concatenate 'string "a" +fts-highlight-start+ "b")))))

(test an-empty-or-nul-query-is-refused
  (is (equal "SESSION_QUERY_INVALID_QUERY" (code-of (lambda () (normalize-query "   ")))))
  (is (equal "SESSION_QUERY_INVALID_QUERY" (code-of (lambda () (normalize-query "")))))
  (is (equal "SESSION_QUERY_INVALID_QUERY"
             (code-of (lambda () (normalize-query (format nil "a~cb" #\Null))))))
  (is (equal "SESSION_QUERY_INVALID_QUERY" (code-of (lambda () (normalize-query 42))))))
