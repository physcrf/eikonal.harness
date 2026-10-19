;;;; corpus.lisp --- the live-preferred corpus

(in-package #:eikonal.harness.session-query.session-query/tests)

(in-suite session-query-suite)

(defun snapshot (id created-at &key cwd parent (format-status nil))
  (list :header (append (list :id id :created-at created-at)
                        (when cwd (list :cwd cwd))
                        (when parent (list :parent-session parent)))
        :format-status format-status))

(defun record-ids (records)
  (mapcar (lambda (record) (getf (getf record :header) :id)) records))

;;; ---------------------------------------------------------------------------
;;; Merging and ordering
;;;

(test the-corpus-is-newest-first-and-ties-break-by-id
  (let* ((live (list (snapshot "b" 10) (snapshot "a" 10) (snapshot "c" 20)))
         (records (merge-corpus live '())))
    ;; c is newest; a and b share an instant and sort by id.
    (is (equal '("c" "a" "b") (record-ids records)))))

(test live-precedence-keeps-the-live-header-and-sets-both-flags
  (let* ((persisted (list (snapshot "s1" 10 :cwd "/old")))
         (live (list (snapshot "s1" 10 :cwd "/new")))
         (records (merge-corpus live persisted)))
    (is (= 1 (length records)))
    (let ((record (first records)))
      (is (getf record :live))
      (is (getf record :persisted))
      ;; The live session is the authority on its own header.
      (is (equal "/new" (getf (getf record :header) :cwd)))
      (is (eq :current (getf record :format-status))))))

(test a-persisted-only-session-carries-its-format-status
  (let* ((persisted (list (snapshot "s1" 10 :format-status :migration-required)))
         (records (merge-corpus '() persisted)))
    (is (null (getf (first records) :live)))
    (is (getf (first records) :persisted))
    (is (eq :migration-required (getf (first records) :format-status)))))

;;; ---------------------------------------------------------------------------
;;; Batch projection order
;;;

(test a-batch-answers-in-the-callers-order
  (let* ((ids '("a" "b" "c"))
         (results (list (cons "c" (list :status :fulfilled :value 3))
                        (cons "a" (list :status :rejected :reason "boom"))))
         (ordered (ordered-projection-results ids results)))
    ;; Requested order, not completion order; a missing result is a rejection.
    (is (equal '(("a" . :rejected) ("b" . :rejected) ("c" . :fulfilled))
               (mapcar (lambda (result)
                         (cons (getf result :id) (getf result :status)))
                       ;; The list carries no ids, so it is zipped by position instead.
                       (loop for id in ids for result in ordered
                             collect (append (list :id id) (list :status (getf result :status)))))))))

(test a-missing-session-is-a-typed-failure
  (let ((caught (handler-case (progn (session-not-found "nope") nil)
                  (session-query-error (condition) condition))))
    (is (equal "SESSION_QUERY_SESSION_NOT_FOUND" (session-query-error-code caught)))
    (is (search "nope" (session-query-error-message caught)))))

;;; ---------------------------------------------------------------------------
;;; Header compatibility
;;;

(defun header-of (id created-at &rest options)
  "The header a SNAPSHOT carries."
  (getf (apply #'snapshot id created-at options) :header))

(test identical-headers-are-the-same-source
  (assert-session-headers-compatible (header-of "s1" 10 :cwd "/x") (header-of "s1" 10 :cwd "/x"))
  ;; An absent delegation depth and a stated zero agree.
  (assert-session-headers-compatible (header-of "s1" 10) (header-of "s1" 10))
  ;; The assertion answers NIL on success, which is what the identity check above assumes.
  (is (null (assert-session-headers-compatible (header-of "s1" 10) (header-of "s1" 10)))))

(test incompatible-headers-are-a-source-conflict
  (dolist (other (list (header-of "s2" 10)
                       (header-of "s1" 11)
                       (header-of "s1" 10 :cwd "/y")
                       (header-of "s1" 10 :parent "p")))
    (let ((caught (handler-case (progn (assert-session-headers-compatible
                                       (header-of "s1" 10) other)
                                      nil)
                    (session-query-error (condition) condition))))
      (is (equal "SESSION_QUERY_SOURCE_CONFLICT" (session-query-error-code caught)))))
  ;; A different depth is a conflict too.
  (let ((a (header-of "s1" 10))
        (b (header-of "s1" 10)))
    (setf (getf b :delegation-depth) 2)
    (let ((caught nil))
      (handler-case (assert-session-headers-compatible a b)
        (session-query-error () (setf caught t)))
      (is (not (null caught))))))
