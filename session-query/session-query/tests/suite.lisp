;;;; suite.lisp --- the filter layer

(in-package #:eikonal.harness.session-query.session-query/tests)

(def-suite session-query-suite :description "The session query's filter layer.")

(in-suite session-query-suite)

(defun invalid-p (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (session-query-error (condition) (setf caught (session-query-error-code condition))))
    (equal "SESSION_QUERY_INVALID_FILTER" caught)))

(defun record (&key (id "s1") cwd created-at parent (live t) (persisted t))
  (list :header (append (list :id id :created-at created-at)
                        (when cwd (list :cwd cwd))
                        (when parent (list :parent-session parent)))
        :live live :persisted persisted))

(defun document (&key (seq 1) (time 100) (type "user/message") (surface :current)
                      (text "hello world"))
  (list :seq seq :time time :type type :surface surface :text text))

;;; ---------------------------------------------------------------------------
;;; The literal text filter
;;; ---------------------------------------------------------------------------

(test a-text-filter-matches-literally-and-flexibly
  (let ((scanner (compile-session-text-filter " hello   world ")))
    ;; Whitespace between the parts is flexible and the match ignores case.
    (is (ppcre:scan scanner "say hello world"))
    (is (ppcre:scan scanner "hello    WORLD")))
  ;; Regex metacharacters are literal, so a search cannot smuggle a pattern.
  (let ((scanner (compile-session-text-filter "a.b")))
    (is (ppcre:scan scanner "x a.b y"))
    (is (not (ppcre:scan scanner "axb")))))

(test an-empty-text-filter-is-refused
  (is (invalid-p (lambda () (compile-session-text-filter ""))))
  ;; A literal tab, not the character `t'.
  (is (invalid-p (lambda () (compile-session-text-filter (format nil "   ~c " #\Tab)))))
  (is (invalid-p (lambda () (compile-session-text-filter 42)))))

;;; ---------------------------------------------------------------------------
;;; Materializing
;;; ---------------------------------------------------------------------------

(test session-filters-are-validated-and-copied
  (let* ((values (list "a"))
         (filters (materialize-session-result-filters
                   (list (list :kind :id :values values)
                         (list :kind :created-at :from 1 :to 5)
                         (list :kind :availability :values (list :live))))))
    (is (equal 3 (length filters)))
    ;; The copy is detached: changing the caller's list changes nothing.
    (push "b" values)
    (is (equal '("a") (getf (first filters) :values))))
  ;; Every refusal names its own rule.
  (is (invalid-p (lambda () (materialize-session-result-filters
                             (list (list :kind :id :values "not-a-list"))))))
  (is (invalid-p (lambda () (materialize-session-result-filters
                             (list (list :kind :id :values (list 1))))))
      )
  (is (invalid-p (lambda () (materialize-session-result-filters
                             (list (list :kind :availability :values (list :ghost)))))))
  (is (invalid-p (lambda () (materialize-session-result-filters
                             (list (list :kind :created-at :from 5 :to 1))))))
  (is (invalid-p (lambda () (materialize-session-result-filters
                             (list (list :kind :unknown)))))))

(test event-filters-are-validated-and-copied
  (let ((filters (materialize-session-event-result-filters
                  (list (list :kind :seq :from 1)
                        (list :kind :surface :values (list :current :shadowed))
                        (list :kind :text :text "hello")))))
    (is (equal 3 (length filters))))
  (is (invalid-p (lambda () (materialize-session-event-result-filters
                             (list (list :kind :surface :values (list :visible)))))))
  (is (invalid-p (lambda () (materialize-session-event-result-filters
                             (list (list :kind :text :text nil))))))
  (is (invalid-p (lambda () (materialize-session-event-result-filters
                             (list (list :kind :seq :from 1.5 :to "x")))))))

;;; ---------------------------------------------------------------------------
;;; Applying
;;; ---------------------------------------------------------------------------

(test session-filters-and-across-clauses-and-or-within-one
  (let* ((records (list (record :id "a" :cwd "/x" :created-at 10 :live t :persisted nil)
                        (record :id "b" :cwd "/y" :created-at 20 :live nil :persisted t)
                        (record :id "c" :created-at 30 :live t :persisted t)))
         (filters (materialize-session-result-filters
                   (list (list :kind :id :values (list "a" "b" "c"))
                         (list :kind :availability :values (list :live))))))
    (is (equal '("a" "c") (mapcar (lambda (r) (getf (getf r :header) :id))
                                  (filter-session-results records filters)))))
  ;; The cwd clause ORs its values and matches an absent cwd against NIL.
  (let* ((records (list (record :id "a" :cwd "/x") (record :id "b")))
         (filters (materialize-session-result-filters
                   (list (list :kind :cwd :values (list "/x" nil))))))
    (is (equal 2 (length (filter-session-results records filters)))))
  ;; The created-at range bounds both ends.
  (let* ((records (list (record :id "a" :created-at 10) (record :id "b" :created-at 20)))
         (filters (materialize-session-result-filters
                   (list (list :kind :created-at :from 15 :to 25)))))
    (is (equal '("b") (mapcar (lambda (r) (getf (getf r :header) :id))
                              (filter-session-results records filters))))))

(test event-filters-match-text-and-metadata
  (let* ((documents (list (document :seq 1 :text "hello world")
                          (document :seq 2 :text "goodbye" :surface :shadowed)
                          (document :seq 3 :type "assistant/message" :text "HELLO")))
         (filters (materialize-session-event-result-filters
                   (list (list :kind :text :text "hello")))))
    ;; The text clause ignores case and finds both spellings.
    (is (equal '(1 3) (mapcar (lambda (d) (getf d :seq))
                              (filter-session-event-documents documents filters)))))
  (let* ((documents (list (document :seq 1) (document :seq 2 :surface :shadowed)))
         (filters (materialize-session-event-result-filters
                   (list (list :kind :surface :values (list :current))))))
    (is (equal '(1) (mapcar (lambda (d) (getf d :seq))
                            (filter-session-event-documents documents filters))))))

(eikonal.harness.util.test-support:define-test-runner run-tests session-query-suite "Harness session query filters Common Lisp port")
