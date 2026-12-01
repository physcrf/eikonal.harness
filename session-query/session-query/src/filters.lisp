;;;; filters.lisp --- the logical-session and event-text predicates
;;;;
;;;; Port of `packages/session-query/session-query/src/filters.ts': the pure, provider-
;;;; independent half of a session query — materializing caller-owned filters (validate and
;;;; detach them before an asynchronous boundary), applying them with AND across clauses and
;;;; OR within one, and compiling a literal text filter that cannot smuggle a pattern.
;;;;
;;;; Differences from the original:
;;;;   Filters are keyword plists
;;;;     `(:kind :id :values ("…"))', `(:kind :created-at :from N [:to N])',
;;;;     `(:kind :text :text "…")'.  A record is
;;;;     `(:header (:id … [:cwd …] :created-at N [:parent-session …]) :live B :persisted B)'
;;;;     and a document `(:seq N :time N :type "…" :surface :current|:shadowed|:log-only :text "…")'.
;;;;   The text filter compiles to a scanner
;;;;     The original answers a `RegExp'; this port answers a CL-PPCRE scanner with the same
;;;;     semantics: literal parts, `\s+' between them, case-insensitive.

(in-package #:eikonal.harness.session-query.session-query)

(define-condition session-query-error (error)
  ((message-text :initarg :message-text :reader session-query-error-message)
   (code :initarg :code :initform "SESSION_QUERY_INVALID_FILTER"
         :reader session-query-error-code))
  (:report (lambda (condition stream)
             (write-string (session-query-error-message condition) stream))))

(alexandria:define-constant +session-filter-kinds+ '(:id :cwd :created-at :parent :availability)
  :test #'equalp
  :documentation "The clauses a logical-session query accepts.")

(alexandria:define-constant +event-filter-kinds+ '(:seq :time :type :surface :text)
  :test #'equalp
  :documentation "The clauses an event query accepts.")

(alexandria:define-constant +availability-values+ '(:live :persisted)
  :test #'equalp
  :documentation "The availability values a filter may name.")

(alexandria:define-constant +surface-values+ '(:current :shadowed :log-only)
  :test #'equalp
  :documentation "The surfaces an event filter may name.")

(defun %invalid (format-control &rest arguments)
  (error 'session-query-error
         :code "SESSION_QUERY_INVALID_FILTER"
         :message-text (apply #'format nil format-control arguments)))

;;; ---------------------------------------------------------------------------
;;; Compiling a literal text filter
;;; ---------------------------------------------------------------------------

(defun compile-session-text-filter (text)
  "TEXT compiled to a case-insensitive, whitespace-flexible scanner.

The caller supplies literal text, not a pattern: every part is regex-quoted and the parts
are joined by `\\s+', so a search for `a.b' finds the three characters and never `axb'.
An empty or whitespace-only filter is refused — it would match everything."
  (unless (stringp text)
    (%invalid "session text filter text must be a string"))
  (let* ((trimmed (string-trim '(#\Space #\Tab #\Newline #\Return) text)))
    (when (zerop (length trimmed))
      (error 'session-query-error
             :code "SESSION_QUERY_INVALID_FILTER"
             :message-text "session text filter must contain non-whitespace text"))
    (let* ((parts (remove "" (uiop:split-string trimmed
                                                :separator '(#\Space #\Tab #\Newline #\Return))
                          :test #'equal))
           (pattern (format nil "~{~a~^\\s+~}" (mapcar #'ppcre:quote-meta-chars parts))))
      (ppcre:create-scanner pattern :case-insensitive-mode t))))

;;; ---------------------------------------------------------------------------
;;; Materializing filters
;;; ---------------------------------------------------------------------------

(defun %string-vector (kind values &optional (nullable nil))
  "VALUES validated as a list of strings (or NIL when NULLABLE), and copied."
  (unless (listp values)
    (%invalid "filters must be an array"))
  (dolist (value values)
    (unless (or (stringp value) (and nullable (null value)))
      (%invalid "~(~a~) filter values must be an array of strings~:[~; or null~]"
                kind nullable)))
  (copy-list values))

(defun %value-list (kind values)
  "VALUES validated as a list of value names (strings or keywords), and normalized.

A filter arrives from JSON, where a value is a string; a Lisp caller naturally writes a
keyword.  Both name the same value, and the predicate compares keywords, so the clause
carries the keyword."
  (unless (listp values)
    (%invalid "filters must be an array"))
  (loop for value in values
        collect (cond
                  ((keywordp value) value)
                  ((stringp value) (intern (string-upcase value) :keyword))
                  (t (%invalid "~(~a~) filter values must be an array of strings" kind)))))

(defun %allowed-values (kind values allowed)
  (dolist (value values)
    (unless (member value allowed :test #'eq)
      (%invalid "session ~(~a~) filter contains unknown value ~s" kind
                (string-downcase (symbol-name value)))))
  values)

(defun %range (kind from to)
  "FROM and TO validated as a range, answering them for the clause KIND."
  (flet ((number-p (value)
           ;; A finite number: NaN and the infinities are not valid bounds.
           (and (realp value)
                (or (not (floatp value))
                    (and (not (sb-ext:float-nan-p value))
                         (not (sb-ext:float-infinity-p value)))))))
    (when (and from (not (number-p from)))
      (%invalid "~(~a~) filter from must be finite" kind))
    (when (and to (not (number-p to)))
      (%invalid "~(~a~) filter to must be finite" kind))
    (when (and from to (> from to))
      (%invalid "~(~a~) filter from must be less than or equal to to" kind)))
  (append (list :kind kind)
          (when from (list :from from))
          (when to (list :to to))))

(defun materialize-session-result-filters (filters)
  "FILTERS validated and copied, so the caller cannot change them under an async query.

Answers the detached clauses in the order they arrived; an unknown kind is refused with
the kind it named."
  (unless (listp filters)
    (%invalid "filters must be an array"))
  (loop for filter in filters
        collect (let ((kind (getf filter :kind)))
                  (case kind
                    (:id (list :kind :id :values (%string-vector kind (getf filter :values))))
                    (:cwd (list :kind :cwd
                                :values (%string-vector kind (getf filter :values) t)))
                    (:created-at (%range kind (getf filter :from) (getf filter :to)))
                    (:parent (list :kind :parent
                                   :values (%string-vector kind (getf filter :values) t)))
                    (:availability
                     (list :kind :availability
                           :values (%allowed-values kind
                                                    (%value-list kind (getf filter :values))
                                                    +availability-values+)))
                    (t (%invalid "session ~a" (if (keywordp kind)
                                                  (format nil "unknown filter kind ~s" kind)
                                                  "unknown filter kind (missing)")))))))

(defun materialize-session-event-result-filters (filters)
  "The event clauses of FILTERS validated and copied."
  (unless (listp filters)
    (%invalid "filters must be an array"))
  (loop for filter in filters
        collect (let ((kind (getf filter :kind)))
                  (case kind
                    (:seq (%range kind (getf filter :from) (getf filter :to)))
                    (:time (%range kind (getf filter :from) (getf filter :to)))
                    (:type (list :kind :type :values (%string-vector kind (getf filter :values))))
                    (:surface
                     (list :kind :surface
                           :values (%allowed-values kind
                                                    (%value-list kind (getf filter :values))
                                                    +surface-values+)))
                    (:text (progn
                             (unless (stringp (getf filter :text))
                               (%invalid "text filter text must be a string"))
                             (list :kind :text :text (getf filter :text))))
                    (t (%invalid "session ~a" (if (keywordp kind)
                                                  (format nil "unknown filter kind ~s" kind)
                                                  "unknown filter kind (missing)")))))))

;;; ---------------------------------------------------------------------------
;;; Applying filters
;;; ---------------------------------------------------------------------------

(defun %matches-range (value from to)
  (and (or (null from) (>= value from))
       (or (null to) (<= value to))))

(defun %session-predicate (filter)
  "FILTER as a predicate over one logical-session record."
  (let ((kind (getf filter :kind)))
    (case kind
      (:id (let ((values (getf filter :values)))
             (lambda (record) (member (getf (getf record :header) :id) values
                                      :test #'equal))))
      (:cwd (let ((values (getf filter :values)))
              (lambda (record) (member (getf (getf record :header) :cwd) values
                                       :test #'equal))))
      (:created-at (let* ((clause (%range kind (getf filter :from) (getf filter :to)))
                          (from (getf clause :from))
                          (to (getf clause :to)))
                     (lambda (record)
                       (%matches-range (getf (getf record :header) :created-at) from to))))
      (:parent (let ((values (getf filter :values)))
                 (lambda (record) (member (getf (getf record :header) :parent-session) values
                                          :test #'equal))))
      (:availability
       (let ((values (%allowed-values kind (getf filter :values) +availability-values+)))
         (lambda (record)
           (some (lambda (value)
                   (ecase value
                     (:live (getf record :live))
                     (:persisted (getf record :persisted))))
                 values))))
      (t (%invalid "session ~a" (if (keywordp kind)
                                    (format nil "unknown filter kind ~s" kind)
                                    "unknown filter kind (missing)"))))))

(defun %event-predicate (filter)
  "FILTER as a predicate over one extracted event document."
  (let ((kind (getf filter :kind)))
    (case kind
      (:seq (let* ((clause (%range kind (getf filter :from) (getf filter :to)))
                   (from (getf clause :from))
                   (to (getf clause :to)))
              (lambda (document) (%matches-range (getf document :seq) from to))))
      (:time (let* ((clause (%range kind (getf filter :from) (getf filter :to)))
                    (from (getf clause :from))
                    (to (getf clause :to)))
               (lambda (document) (%matches-range (getf document :time) from to))))
      (:type (let ((values (getf filter :values)))
               (lambda (document) (member (getf document :type) values :test #'equal))))
      (:surface (let ((values (%allowed-values kind (getf filter :values) +surface-values+)))
                  (lambda (document) (member (getf document :surface) values :test #'eq))))
      (:text (let ((scanner (compile-session-text-filter (getf filter :text))))
               (lambda (document) (and (ppcre:scan scanner (getf document :text)) t))))
      (t (%invalid "session ~a" (if (keywordp kind)
                                    (format nil "unknown filter kind ~s" kind)
                                    "unknown filter kind (missing)"))))))

(defun filter-session-results (records &optional (filters '()))
  "RECORDS accepted by every clause in FILTERS, in input order."
  (let ((predicates (mapcar #'%session-predicate filters)))
    (remove-if-not (lambda (record) (every (lambda (predicate) (funcall predicate record))
                                           predicates))
                   records)))

(defun filter-session-event-documents (documents &optional (filters '()))
  "DOCUMENTS accepted by every clause in FILTERS, in input order."
  (let ((predicates (mapcar #'%event-predicate filters)))
    (remove-if-not (lambda (document) (every (lambda (predicate) (funcall predicate document))
                                             predicates))
                   documents)))
