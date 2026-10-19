;;;; validate.lisp --- what the Schedule tools accept and refuse
;;;;
;;;; Port of the validation half of `packages/schedule/tool-schedule/src/index.ts':
;;;; the refusal values, the create and update argument checks, the timing change an
;;;; update carries, and the delegated-caller refusal.
;;;;
;;;; Differences from the original:
;;;;   A refusal is a plist, not an exception
;;;;     The original returns `{ code, message }' values from `execute'; a tool that
;;;;     refuses is not a tool that failed.  `SCHEDULE-TOOL-ERROR' carries the same two
;;;;     members.
;;;;   Arguments are keyword plists
;;;;     `ARGS-FROM-JSON' re-keys the wire object's string members as keywords, so the
;;;;     validators read `:EVERY-SECONDS' the way the original reads `every_seconds'.
;;;;   The tool schemas are data
;;;;     `CREATE-PARAMETERS' and the rest are the parameter maps
;;;;     `define-tool' compiles; the descriptions travel with them.

(in-package #:eikonal.harness.schedule.tool-schedule)

(defparameter +min-every-interval-seconds+ 60
  "The fixed lower bound of a fixed-rate reminder, as the schedule package states it.")

(defparameter +max-title-length+ 120
  "Longest task title, as the schedule package bounds it.")

(defparameter +required-title-message+
  "title is required and must be non-empty after trimming."
  "The refusal a blank title always produces.")

(defparameter +valid-create-keys+
  '(:prompt :title :after-seconds :at :every-seconds :daily :weekly :cron)
  "Every member `schedule_create` accepts.")

(defparameter +valid-update-keys+
  '(:id :title :prompt :at :every-seconds :daily :weekly :cron)
  "Every member `schedule_update` accepts.")

(defstruct (schedule-tool-error (:constructor make-schedule-tool-error (code message)))
  "A refusal a Schedule tool answers instead of an operation."
  (code nil :read-only t)
  (message "" :read-only t))

(defun args-from-json (object)
  "OBJECT, a wire argument object, re-keyed as a keyword plist.

Only an object whose members are all strings is converted; anything else answers NIL,
which the validators then refuse as an unknown member."
  (let ((args '()))
    (loop for (name value) on object by #'cddr
          do (if (stringp name)
                 ;; A wire name spells underscores; the validators' keywords spell
                 ;; hyphens, so the conversion is part of re-keying.
                 (setf args
                       (append args
                               (list (intern (substitute #\- #\_ (string-upcase name))
                                             :keyword)
                                     value)))
                 (return-from args-from-json nil)))
    args))

(defun %arg (args key)
  (getf args key))

(defun %member-p (args key)
  (not (null (member key args :test #'eq))))

(defun selector-count (args &optional (keys '(:after-seconds :at :every-seconds :daily :weekly :cron)))
  "How many of KEYS ARGS supplies."
  (loop for key in keys count (and (%member-p args key) t)))

(defun invalid-interval (every-seconds)
  "The refusal EVERY-SECONDS produces, or NIL."
  ;; NIL is the absent interval, as the original's `undefined' is.
  (when every-seconds
    (cond
      ((not (integerp every-seconds))
       (make-schedule-tool-error :invalid-rule "every_seconds must be a safe integer."))
      ((< every-seconds +min-every-interval-seconds+)
       (make-schedule-tool-error
        :frequency-too-high
        (format nil "every_seconds must be at least ~a." +min-every-interval-seconds+)))
      (t nil))))

(defun %blank-p (value)
  (or (not (stringp value))
      (zerop (length (string-trim '(#\Space #\Tab) value)))))

(defun %title-refusal (title)
  "The refusal a supplied TITLE produces, or NIL."
  (when (%blank-p title)
    (return-from %title-refusal
      (make-schedule-tool-error :invalid-prompt +required-title-message+)))
  (when (> (length (string-trim '(#\Space #\Tab) title)) +max-title-length+)
    (make-schedule-tool-error
     :invalid-prompt
     (format nil "title must be at most ~a characters." +max-title-length+))))

(defun validate-create-args (args)
  "The refusal `schedule_create' ARGS produce, or NIL."
  (when (or (loop for (key nil) on args by #'cddr
                  thereis (not (member key +valid-create-keys+ :test #'eq)))
            (/= 1 (selector-count args)))
    (return-from validate-create-args
      (make-schedule-tool-error
       :invalid-selector
       "schedule_create accepts exactly one of after_seconds, at, every_seconds, daily, weekly, or cron.")))
  (when (%blank-p (%arg args :prompt))
    (return-from validate-create-args
      (make-schedule-tool-error :invalid-prompt "prompt must be non-empty after trimming.")))
  ;; A missing title reads as blank, which is the refusal the original states.
  (let ((title-refusal (%title-refusal (%arg args :title))))
    (when title-refusal (return-from validate-create-args title-refusal)))
  (when (and (%member-p args :after-seconds)
             (or (not (integerp (%arg args :after-seconds)))
                 (not (plusp (%arg args :after-seconds)))))
    (return-from validate-create-args
      (make-schedule-tool-error :invalid-rule "after_seconds must be a positive safe integer.")))
  (invalid-interval (%arg args :every-seconds)))

(defun validate-update-args (args)
  "The refusal `schedule_update' ARGS produce, or NIL."
  (let ((selectors (selector-count args)))
    (when (or (loop for (key nil) on args by #'cddr
                    thereis (not (member key +valid-update-keys+ :test #'eq)))
              (> selectors 1))
      (return-from validate-update-args
        (make-schedule-tool-error
         :invalid-selector
         "schedule_update accepts at most one of at, every_seconds, daily, weekly, or cron."))))
  (let ((id (%arg args :id)))
    (when (or (not (stringp id))
              (zerop (length id))
              (not (equal id (string-trim '(#\Space #\Tab) id))))
      (return-from validate-update-args
        (make-schedule-tool-error
         :invalid-rule
         "schedule_update id must be non-empty without surrounding whitespace."))))
  (when (and (zerop (selector-count args))
             (not (%member-p args :title))
             (not (%member-p args :prompt)))
    (return-from validate-update-args
      (make-schedule-tool-error
       :invalid-selector
       "schedule_update needs a new title, prompt, or one of at, every_seconds, daily, weekly, or cron.")))
  (when (and (%member-p args :title) (%blank-p (%arg args :title)))
    (return-from validate-update-args
      (make-schedule-tool-error :invalid-prompt +required-title-message+)))
  (when (%member-p args :title)
    (let ((refusal (%title-refusal (%arg args :title))))
      (when refusal (return-from validate-update-args refusal))))
  (when (and (%member-p args :prompt) (%blank-p (%arg args :prompt)))
    (return-from validate-update-args
      (make-schedule-tool-error :invalid-prompt "prompt must be non-empty after trimming.")))
  (invalid-interval (%arg args :every-seconds)))

(defun timing-change-from (args)
  "The one timing replacement ARGS carries, or NIL when the target stays."
  (cond
    ((%member-p args :at) (list :kind :at :value (%arg args :at)))
    ((%member-p args :every-seconds)
     (list :kind :every :value (%arg args :every-seconds)))
    ((%member-p args :daily) (list :kind :daily :value (%arg args :daily)))
    ((%member-p args :weekly) (list :kind :weekly :value (%arg args :weekly)))
    ((%member-p args :cron) (list :kind :cron :value (%arg args :cron)))
    (t nil)))

(defun subagent-caller-refusal (delegation-depth)
  "The refusal a delegated caller gets, or NIL.

A subagent cannot use reminders: its session ends with the delegation, so a reminder
would outlive the only scope that could deliver it."
  (when (and delegation-depth (plusp delegation-depth))
    (make-schedule-tool-error
     :subagent-session
     "A delegated subagent cannot use reminders.")))
