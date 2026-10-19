;;;; where.lisp --- compiled predicates

(in-package #:eikonal.harness.session-query.session-query-sqlite/tests)

(in-suite sqlite-index-suite)

;;; ---------------------------------------------------------------------------
;;; Session predicates
;;;

(test a-list-filter-becomes-placeholders
  (let ((fragment (build-session-where (list (list :kind :id :values '("a" "b"))))))
    (is (equal "session_id IN (?, ?)" (getf fragment :sql)))
    (is (equal '("a" "b") (getf fragment :params)))
    (is (= 1 (getf fragment :predicate-count)))))

(test an-empty-value-list-matches-nothing
  ;; `0' is the false predicate: a filter that selected nothing must not match everything.
  (let ((fragment (build-session-where (list (list :kind :id :values '())))))
    (is (equal "0" (getf fragment :sql)))
    (is (null (getf fragment :params)))))

(test a-nullable-filter-can-select-absence
  ;; A missing parent is `IS NULL', not a binding.
  (let ((fragment (build-session-where (list (list :kind :parent :values '("p" nil))))))
    (is (equal "(parent_session IN (?) OR parent_session IS NULL)" (getf fragment :sql)))
    (is (equal '("p") (getf fragment :params))))
  ;; Only NIL selected.
  (let ((fragment (build-session-where (list (list :kind :cwd :values '(nil))))))
    (is (equal "(cwd IS NULL)" (getf fragment :sql)))
    (is (null (getf fragment :params)))))

(test a-range-filter-binds-both-bounds-in-order
  (let ((fragment (build-session-where (list (list :kind :created-at :from 1 :to 9)))))
    (is (equal "CAST(created_at AS INTEGER) >= ? AND CAST(created_at AS INTEGER) <= ?"
               (getf fragment :sql)))
    (is (equal '(1 9) (getf fragment :params))))
  ;; One bound is one clause.
  (is (equal "CAST(created_at AS INTEGER) >= ?"
             (getf (build-session-where (list (list :kind :created-at :from 1))) :sql))))

(test availability-selects-one-column-and-a-set-is-a-tautology
  (is (equal "live = 1"
             (getf (build-session-where (list (list :kind :availability :values '(:live)))) :sql)))
  (is (equal "persisted = 1"
             (getf (build-session-where (list (list :kind :availability :values '(:persisted))))
                   :sql)))
  ;; Both avatars of one set: every record is one of the two, so no clause is added.
  (is (equal ""
             (getf (build-session-where (list (list :kind :availability
                                                     :values '(:live :persisted))))
                   :sql)))
  ;; An empty set and an unknown value are handled differently.
  (is (equal "0" (getf (build-session-where (list (list :kind :availability :values '()))) :sql)))
  (is (equal "SESSION_QUERY_INVALID_FILTER"
             (code-of (lambda ()
                        (build-session-where (list (list :kind :availability
                                                         :values '(:ghost)))))))))

(test clauses-join-with-and-in-filter-order
  (let ((fragment (build-session-where (list (list :kind :id :values '("a"))
                                              (list :kind :created-at :from 5)))))
    (is (equal "session_id IN (?) AND CAST(created_at AS INTEGER) >= ?" (getf fragment :sql)))
    (is (equal '("a" 5) (getf fragment :params)))
    (is (= 2 (getf fragment :predicate-count)))
    ;; More predicates than FTS5's budget is refused.
    (let ((too-many (loop for index from 1 to (1+ +sqlite-fts5-outer-predicate-limit+)
                          collect (list :kind :id :values (list (format nil "s~a" index))))))
      (is (equal "SESSION_QUERY_INVALID_FILTER"
                 (code-of (lambda () (build-session-where too-many))))))))

;;; ---------------------------------------------------------------------------
;;; Event predicates
;;;

(test event-filters-compile-against-document-columns
  (let ((fragment (build-event-where (list (list :kind :seq :from 3)
                                           (list :kind :type :values '("user/message"))
                                           (list :kind :surface :values '("current"))))))
    (is (equal "CAST(seq AS INTEGER) >= ? AND type IN (?) AND surface IN (?)"
               (getf fragment :sql)))
    (is (equal '(3 "user/message" "current") (getf fragment :params))))
  ;; Time is a number range on its own column.
  (is (equal "CAST(time AS INTEGER) >= ?"
             (getf (build-event-where (list (list :kind :time :from 10))) :sql)))
  ;; An unknown kind is refused rather than silently dropped.
  (is (equal "SESSION_QUERY_INVALID_FILTER"
             (code-of (lambda () (build-event-where (list (list :kind :mystery))))))))

(test the-binding-budget-is-enforced-across-clauses
  ;; One list filter whose values alone exceed SQLite's portable binding ceiling is refused.
  (is (equal "SESSION_QUERY_INVALID_FILTER"
             (code-of (lambda ()
                        (build-session-where
                         (list (list :kind :id
                                     :values (loop for index from 1 to 40000
                                                   collect (format nil "s~a" index))))))))))
