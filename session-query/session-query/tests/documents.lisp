;;;; documents.lisp --- surface-aware records and documents

(in-package #:eikonal.harness.session-query.session-query/tests)

(in-suite session-query-suite)

;;; ---------------------------------------------------------------------------
;;; The classification table (fold parts supplied directly)
;;;

(test the-surface-table-names-current-shadowed-and-log-only
  (let* ((nodes (vector 1 3))
         (replacements (list (list :seq 4 :start 1 :end 3 :shadowed-seqs (list 2))))
         (table (surface-by-seq nodes replacements)))
    (is (eq :current (gethash 1 table)))
    (is (eq :current (gethash 3 table)))
    ;; A replaced event is shadowed even though it is in the log.
    (is (eq :shadowed (gethash 2 table)))
    ;; An event in neither list never reached the model.
    (is (null (gethash 9 table)))))

;;; ---------------------------------------------------------------------------
;;; Records and documents from a real log
;;;

(defun event (&key seq type time data)
  (append (list :seq seq :type type :time (or time (* 10 seq)))
          (when data (list :data data))))

(defun user-event (seq text)
  (event :seq seq :type :user/message
         :data (list :content (vector (list :type :text :text text)))))

(defun bare-session (&rest events)
  "A minimal session whose log is EVENTS, in sequence order."
  (let* ((id "s1")
         (header (list :version eikonal.harness.native.session:+session-format-version+
                       :id id :created-at 0 :is-seeded nil))
         (session (eikonal.harness.native.session:session-create id :header header)))
    (dolist (event events)
      ;; A surface-eligible event must say how it joins the surface.
      (eikonal.harness.native.session:session-append session (getf event :type)
                                       (getf event :data)
                                       :surface-op :append))
    (values session (eikonal.harness.native.session:session-events session 0 nil :decode nil))))

(test a-records-project-every-event-with-its-surface
  (multiple-value-bind (session events) (bare-session (user-event 0 "hello"))
    (declare (ignore session))
    (let ((records (build-session-event-records "s1" events)))
      (is (= (length events) (length records)))
      ;; The user message reached the model, so its surface is current.
      (is (eq :current (getf (first records) :surface)))
      (is (eq :user/message (getf (first records) :type)))
      (is (equal "s1" (getf (first records) :session-id))))))

(test documents-carry-text-and-skip-structural-events
  (multiple-value-bind (session events) (bare-session (user-event 0 "  hello  "))
    (declare (ignore session))
    (let ((documents (build-session-event-search-documents "s1" events)))
      ;; Only the user message is searchable; the entry's own records are structural.
      (is (= 1 (length documents)))
      (is (equal "hello" (getf (first documents) :text)))
      (is (eq :current (getf (first documents) :surface))))))

(test documents-can-be-filtered-by-the-same-clauses
  (multiple-value-bind (session events) (bare-session (user-event 0 "find the needle"))
    (declare (ignore session))
    (let* ((documents (build-session-event-search-documents "s1" events))
           (filters (materialize-session-event-result-filters
                     (list (list :kind :text :text "needle")))))
      (is (= 1 (length (filter-session-event-documents documents filters))))
      (let ((miss (materialize-session-event-result-filters
                   (list (list :kind :text :text "haystack")))))
        (is (null (filter-session-event-documents documents miss)))))))
