;;;; cron.lisp --- the five-field cron dialect: parsing and canonical spelling
;;;;
;;;; Port of the field half of `parseCronExpression' in
;;;; `packages/schedule/schedule/src/domain.ts': one comma-separated field expanded
;;;; to its matched value set, its canonical spelling, and the Vixie star flag.
;;;;
;;;; Differences from the original:
;;;;   A field is a plist
;;;;     `(:name … :min … :max … :canonical-max …)' is the original's CronFieldSpec,
;;;;     and a parsed field is `(:values #() :canonical "…" :star T|NIL)'.
;;;;   The date search is elsewhere
;;;;     `LATEST-CRON-OCCURRENCE' and `NEXT-CRON-TARGET' need the calendar walk; only
;;;;     the dialect is here.

(in-package #:eikonal.harness.schedule.schedule)

(defparameter +cron-fields+
  (vector (list :name "minute" :min 0 :max 59 :canonical-max 59)
          (list :name "hour" :min 0 :max 23 :canonical-max 23)
          (list :name "day-of-month" :min 1 :max 31 :canonical-max 31)
          (list :name "month" :min 1 :max 12 :canonical-max 12)
          ;; Sunday accepts both 0 and 7; the value set folds 7 onto 0.
          (list :name "day-of-week" :min 0 :max 7 :canonical-max 6))
  "The five cron fields, in evaluation order.")

(defun %cron-value (text spec)
  "TEXT as an in-range value of SPEC."
  (let ((value (and (ppcre:scan "^\\d+$" text) (parse-integer text))))
    (unless (and value (<= (getf spec :min) value) (<= value (getf spec :max)))
      (error 'schedule-input-error
             :code :invalid-rule
             :message (format nil "cron.expression ~a field value ~a is outside ~a-~a."
                              (getf spec :name) text (getf spec :min) (getf spec :max))))
    value))

(defun %cron-step (text spec)
  "TEXT as a positive step of SPEC."
  (let ((step (and (ppcre:scan "^\\d+$" text) (parse-integer text))))
    (unless (and step (plusp step))
      (error 'schedule-input-error
             :code :invalid-rule
             :message (format nil "cron.expression ~a field step must be a positive integer."
                              (getf spec :name))))
    step))

(defun %invalid-cron-field (spec element)
  (error 'schedule-input-error
         :code :invalid-rule
         :message (format nil "cron.expression ~a field element ~s must be *, a value, a-b, */n, a-b/n, or a comma-separated list of those."
                          (getf spec :name) element)))

(defun %cron-expand-element (element spec matched)
  "ELEMENT (a value, range, or stepped range) added to MATCHED."
  (declare (ignore matched))
  (let ((ok (ppcre:scan "^(\\d+)(?:-(\\d+))?(?:/(\\d+))?$" element)))
    (unless ok (%invalid-cron-field spec element))
    (ppcre:register-groups-bind (start-text end-text step-text)
        ("^(\\d+)(?:-(\\d+))?(?:/(\\d+))?$" element)
      (let ((start (%cron-value start-text spec)))
        (cond
          ((null end-text)
           (when step-text (%invalid-cron-field spec element))
           (list start))
          (t
           (let ((last (%cron-value end-text spec)))
             (when (> start last)
               (error 'schedule-input-error
                      :code :invalid-rule
                      :message (format nil "cron.expression ~a field range ~a-~a is inverted."
                                       (getf spec :name) start last)))
             (let ((step (if step-text (%cron-step step-text spec) 1)))
               (loop for value from start to last by step collect value)))))))))

(defun %cron-field-values (raw spec)
  "RAW expanded into its matched values, Sunday folded onto 0."
  (let ((matched '()))
    (dolist (element (uiop:split-string raw :separator ","))
      (when (zerop (length element))
        (error 'schedule-input-error
               :code :invalid-rule
               :message (format nil "cron.expression ~a field must not contain an empty list element."
                                (getf spec :name))))
      (cond
        ((equal element "*")
         (loop for value from (getf spec :min) to (getf spec :max)
               do (pushnew value matched)))
        ((and (plusp (length element)) (char= (char element 0) #\*))
         (let ((step-text (and (ppcre:scan "^\\*/\\d+$" element) (subseq element 2))))
           (unless step-text (%invalid-cron-field spec element))
           (let ((step (%cron-step step-text spec)))
             (loop for value from (getf spec :min) to (getf spec :max) by step
                   do (pushnew value matched)))))
        (t (dolist (value (%cron-expand-element element spec matched))
               (pushnew value matched)))))
    (let ((values '()))
      (dolist (value matched)
        (pushnew (if (and (/= (getf spec :canonical-max) (getf spec :max))
                          (= value (getf spec :max)))
                     (getf spec :min)
                     value)
                 values))
      (sort values #'<))))

(defun encode-cron-field (values)
  "VALUES as the shortest equivalent comma-separated cron field."
  (let ((values (coerce values 'list)))
    (cond
      ((null values) (error 'schedule-log-error
                            :message "cron field encoding requires a non-empty value set"))
      ((null (rest values)) (princ-to-string (first values)))
      (t
       (let* ((first (first values))
              (last (car (last values)))
              (step (- (second values) first))
              (uniform (loop for (left right) on values
                             while (cddr (member left values :test #'eq))
                             always (= (- (second (member left values :test #'eq)) left) step))))
         (declare (ignore last))
         (let ((last (car (last values))))
           (when uniform
             (return-from encode-cron-field
               (cond ((= step 1) (format nil "~a-~a" first last))
                     (t (format nil "~a-~a/~a" first last step)))))
           (let ((parts '())
                 (run-start first))
             (loop for (current previous) on values
                   do (cond ((null previous) nil)
                            ((= current (1+ previous)) nil)
                            (t (push (if (= run-start previous)
                                         (princ-to-string run-start)
                                         (format nil "~a-~a" run-start previous))
                                     parts)
                               (setf run-start current))))
             (push (if (= run-start last)
                       (princ-to-string run-start)
                       (format nil "~a-~a" run-start last))
                   parts)
             (format nil "~{~a~^,~}" (nreverse parts)))))))))

(defun parse-cron-field (raw &optional (spec (aref +cron-fields+ 0)))
  "RAW parsed as one cron field of SPEC."
  (let ((values (%cron-field-values raw spec)))
    (list :values (coerce values 'vector)
          :canonical (encode-cron-field values)
          ;; Vixie's DOM_STAR/DOW_STAR test is the field text's first character.
          :star (and (plusp (length raw)) (char= (char raw 0) #\*)))))

(defun parse-cron-expression (expression)
  "EXPRESSION parsed as the five-field dialect.

Answers `(:fields #(…five parsed fields…) :canonical "…")'."
  (let ((parts (uiop:split-string expression :separator '(#\Space #\Tab))))
    (setf parts (remove-if (lambda (part) (zerop (length part))) parts))
    (unless (= 5 (length parts))
      (error 'schedule-input-error
             :code :invalid-rule
             :message "cron.expression must contain exactly five fields: minute hour day-of-month month day-of-week."))
    (let ((fields (loop for part in parts
                        for index from 0
                        collect (parse-cron-field part (aref +cron-fields+ index)))))
      (list :fields (coerce fields 'vector)
            :canonical (format nil "~{~a~^ ~}"
                               (mapcar (lambda (field) (getf field :canonical)) fields))))))

;;; ---------------------------------------------------------------------------
;;; The date search
;;; ---------------------------------------------------------------------------

(defun cron-date-match (parsed)
  "A predicate of (MONTH DAY ISO-WEEKDAY) under Vixie day-of-month/day-of-week semantics.

When either text starts with `*', both fields must match; only when neither does,
either one suffices."
  (let* ((fields (getf parsed :fields))
         (months (coerce (getf (aref fields 3) :values) 'list))
         (days-of-month (coerce (getf (aref fields 2) :values) 'list))
         ;; Sunday is 7 in ISO terms and 0 in the dialect.
         (days-of-week (coerce (getf (aref fields 4) :values) 'list))
         (dom-restricted (not (getf (aref fields 2) :star)))
         (dow-restricted (not (getf (aref fields 4) :star))))
    (lambda (month day weekday)
      (and (member month months :test #'eql)
           (let ((dom (member day days-of-month :test #'eql))
                 (dow (member (mod weekday 7) days-of-week :test #'eql)))
             (if (and dom-restricted dow-restricted)
                 (or dom dow)
                 (and dom dow)))))))

(defun cron-times (parsed)
  "PARSED's local times of day, ascending, as (HOUR MINUTE) pairs."
  (let* ((fields (getf parsed :fields))
         (hours (coerce (getf (aref fields 1) :values) 'list))
         (minutes (coerce (getf (aref fields 0) :values) 'list)))
    (loop for hour in hours
          append (loop for minute in minutes collect (cons hour minute)))))

(defparameter +cron-search-day-limit+
  (* 366 401)
  "How many local dates a cron walk visits before it is exhausted.")

(defun %local-date-of (epoch-ms offset)
  "The local (VALUES DAY MONTH YEAR ISO-WEEKDAY) of EPOCH-MS."
  (%local-day-fields epoch-ms offset))

(defun %day-epoch (year month day)
  "The epoch of midnight UTC on a calendar date."
  (%epoch-ms year month day 0 0 0 0))

(defun %date-walk (epoch-ms offset step)
  "A function stepping EPOCH-MS by STEP local days: (LAMBDA (N) EPOCH)."
  (lambda (index)
    (+ epoch-ms (* index step 86400 1000))))

(defun next-cron-target (parsed offset floor)
  "The first cron occurrence strictly after FLOOR, or NIL when exhausted."
  (let ((matches (cron-date-match parsed))
        (times (cron-times parsed)))
    (multiple-value-bind (day month year weekday) (%local-date-of floor offset)
      (declare (ignore weekday))
      (block found
        (loop for index from 0 below +cron-search-day-limit+
              do (multiple-value-bind (d mo y dow)
                     (%local-date-of (+ floor (* index 86400 1000)) offset)
                   (declare (ignore dow))
                   (when (funcall matches mo d dow)
                     (dolist (time times)
                       (let ((candidate (- (%epoch-ms y mo d (car time) (cdr time) 0 0)
                                           (* offset 1000))))
                         (when (and (> candidate floor)
                                    (<= +min-four-digit-year-ms+ candidate))
                           (return-from found candidate)))))))
        nil))))

(defun %local-day (epoch-ms offset)
  "The local date of EPOCH-MS, as (VALUES DAY MONTH YEAR ISO-WEEKDAY)."
  (%local-day-fields epoch-ms offset))

(defun latest-cron-occurrence (parsed offset decision saved-target)
  "The latest cron occurrence at or before DECISION, never before SAVED-TARGET."
  (let ((matches (cron-date-match parsed))
        (times (cron-times parsed)))
    (block found
      (loop for index from 0 below +cron-search-day-limit+
            do (multiple-value-bind (d mo y dow)
                   (%local-day (- decision (* index 86400 1000)) offset)
                 (when (funcall matches mo d dow)
                   (dolist (time (reverse times))
                     (let ((candidate (- (%epoch-ms y mo d (car time) (cdr time) 0 0)
                                         (* offset 1000))))
                       (when (and (<= candidate decision)
                                  (>= candidate +min-four-digit-year-ms+))
                         (return-from found (max candidate saved-target))))))))
      saved-target)))

(defun resolve-cron-occurrence (record accepted-at)
  "The latest due occurrence and the next future one of a cron rule."
  (let* ((decision (%decision "cron" accepted-at))
         (saved-target (parse-offset-instant (getf record :scheduled-at)))
         (offset (%zone-offset (getf record :time-zone)))
         (parsed (parse-cron-expression (getf record :expression))))
    (when (< decision saved-target)
      (error 'schedule-log-error
             :message "cron dispatch cannot precede the active scheduledAt"))
    (let* ((occurrence (latest-cron-occurrence parsed offset decision saved-target))
           (next (next-cron-target parsed offset decision)))
      (append (list :occurrence-at (format-offset-instant occurrence))
              (when next (list :next-scheduled-at (format-offset-instant next)))))))
