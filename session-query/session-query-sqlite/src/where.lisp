;;;; where.lisp --- the parameterized predicates a search compiles to
;;;;
;;;; Port of `buildSessionWhere' / `buildEventWhere' and their three clause helpers in
;;;; `packages/session-query/session-query-sqlite/src/query.ts'.  Everything here is about turning
;;;; validated filters into SQL text plus bindings *in placeholder order*: a filter value never
;;;; becomes SQL, only a `?', and a region with no clause means "match nothing" (`0'), never "match
;;;; everything".
;;;;
;;;; Differences from the original:
;;;;   The fragment is a plist
;;;;     `(:sql "…" :params (…) :predicate-count N)' is the original's `SqlWhere'.  The SQL text is
;;;;     the same, because a test can read it.

(in-package #:eikonal.harness.session-query.session-query-sqlite)

(defun %append-list-bindings (params values)
  "VALUES appended to PARAMS, answering `?, ?, …' for them.

The portable binding ceiling is asserted *before* the append: a request that would exceed it must be
refused before a caller builds a statement nobody can execute."
  (assert-portable-binding-count (+ (length params) (length values)))
  (let ((placeholders (make-list (length values) :initial-element "?")))
    (values (format nil "~{~a~^, ~}" placeholders)
            (append params values))))

(defun add-list (clauses params column values)
  "Add `COLUMN IN (…)' for VALUES.

An empty value list adds the false predicate `0': a filter that selected nothing must match nothing,
and dropping the clause would silently match everything."
  (cond
    ((null values)
     (values (append clauses (list "0")) params))
    (t (multiple-value-bind (placeholders bound) (%append-list-bindings params values)
         (values (append clauses (list (format nil "~a IN (~a)" column placeholders)))
                 bound)))))

(defun add-nullable-list (clauses params column values)
  "Add `(COLUMN IN (…) OR COLUMN IS NULL)' for VALUES, one of which may be NIL.

NIL is a value here — an absent parent or cwd — so it becomes `IS NULL' rather than a binding a
placeholder could never carry."
  (cond
    ((null values)
     (values (append clauses (list "0")) params))
    (t
     (let ((concrete (remove nil values))
           (wants-null (member nil values)))
       (multiple-value-bind (placeholders bound)
           (if concrete
               (%append-list-bindings params concrete)
               (values nil params))
         (let ((parts (append (when concrete
                                (list (format nil "~a IN (~a)" column placeholders)))
                              (when wants-null
                                (list (format nil "~a IS NULL" column))))))
           (values (append clauses (list (format nil "(~{~a~^ OR ~})" parts)))
                   bound)))))))

(defun add-range (clauses params column from to)
  "Add the inclusive lower and upper bounds of a numeric range on COLUMN.

`CAST(… AS INTEGER)' matches how the column was written: a JSON number may have arrived as a float,
and SQLite compares the cast form with the integer bound."
  (let ((clauses clauses)
        (params params))
    (when from
      (assert-portable-binding-count (1+ (length params)))
      (setf clauses (append clauses (list (format nil "CAST(~a AS INTEGER) >= ?" column)))
            params (append params (list from))))
    (when to
      (assert-portable-binding-count (1+ (length params)))
      (setf clauses (append clauses (list (format nil "CAST(~a AS INTEGER) <= ?" column)))
            params (append params (list to))))
    (values clauses params)))

(eikonal.harness.util.closed-set:define-closed-set +availability-kinds+ availability-kind-p
  (:live :persisted))

(eikonal.harness.util.closed-set:define-closed-dispatch %availability-column (value) +availability-kinds+
  (:live "live = 1")
  (:persisted "persisted = 1"))

(defun %availability-column-checked (value)
  "The column for VALUE, reported as this provider's own filter error when it is not a member.

The dispatch is exhaustive at compile time; at run time a caller's value still leaves the seam
through the code the service documents, not through a generic closed-set error."
  (handler-case (%availability-column value)
    (eikonal.harness.util.closed-set:closed-set-error ()
      (%fail "SESSION_QUERY_INVALID_FILTER"
             "session availability filter contains unknown value ~s" value))))

(defun %fragment (clauses params)
  (assert-fts5-outer-predicate-count (length clauses))
  (list :sql (format nil "~{~a~^ AND ~}" clauses)
        :params params
        :predicate-count (length clauses)))

(defun %availability-clause (clauses values)
  "CLAUSES with the availability predicate for VALUES.

No values selects nothing (`0'); one value selects its column; a set of both adds no clause at all,
which is the original's behavior: every record is live or persisted, so the clause would be a
tautology."
  (let ((values (remove-duplicates values :test #'eq)))
    (cond
      ((null values) (append clauses (list "0")))
      ((= (length values) 1)
       (append clauses (list (%availability-column-checked (first values)))))
      (t clauses))))

(defun build-session-where (filters)
  "FILTERS compiled against the logical-session columns."
  (let ((clauses '())
        (params '()))
    (dolist (filter filters)
      (let ((kind (getf filter :kind)))
        (case kind
          (:id (multiple-value-setq (clauses params)
                 (add-list clauses params "session_id" (getf filter :values))))
          (:cwd (multiple-value-setq (clauses params)
                  (add-nullable-list clauses params "cwd" (getf filter :values))))
          (:created-at (multiple-value-setq (clauses params)
                         (add-range clauses params "created_at"
                                    (getf filter :from) (getf filter :to))))
          (:parent (multiple-value-setq (clauses params)
                     (add-nullable-list clauses params "parent_session" (getf filter :values))))
          (:availability (setf clauses (%availability-clause clauses (getf filter :values))))
          (t (%fail "SESSION_QUERY_INVALID_FILTER" "unknown session filter ~s" kind)))))
    (%fragment clauses params)))

(defun build-event-where (filters)
  "FILTERS compiled against the search document's columns."
  (let ((clauses '())
        (params '()))
    (dolist (filter filters)
      (let ((kind (getf filter :kind)))
        (case kind
          (:seq (multiple-value-setq (clauses params)
                  (add-range clauses params "seq" (getf filter :from) (getf filter :to))))
          (:time (multiple-value-setq (clauses params)
                   (add-range clauses params "time" (getf filter :from) (getf filter :to))))
          (:type (multiple-value-setq (clauses params)
                   (add-list clauses params "type" (getf filter :values))))
          (:surface (multiple-value-setq (clauses params)
                      (add-list clauses params "surface" (getf filter :values))))
          (t (%fail "SESSION_QUERY_INVALID_FILTER" "unknown event filter ~s" kind)))))
    (%fragment clauses params)))
