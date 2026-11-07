;;;; convert.lisp --- simplifying, localizing, and serializing a schema
;;;;
;;;; Three walks over a schema that do not validate anything: SIMPLIFY strips a
;;;; value back to what was deliberately set, I18N folds locale messages into the
;;;; descriptions, and TO-JSON writes the graph out with shared nodes recorded
;;;; once.

(in-package #:schemastery)

(defun data-array-p (value)
  "Return T when VALUE is an array.

Strings are vectors in CL, so they are excluded; the original's Array.isArray
never counts one either."
  (and (vectorp value) (not (stringp value))))

;;; ---------------------------------------------------------------------------
;;; Simplifying
;;; ---------------------------------------------------------------------------

(defun schema-simplify (schema value)
  "Return VALUE with everything equal to its default stripped out.

What comes back is what was deliberately set, which is what a form should show
and what a config dump should keep.  Anything that reduces to nothing becomes
NIL, the spelling omission takes here.

The original compares the input against the default while passing the dict type
as the equality's strict flag, then compares the result the same way.  Both
comparisons are made here."
  (when (cosmokit:deep-equal value (getf (schema-meta schema) :default)
                             (eq (schema-type schema) :dict))
    (return-from schema-simplify nil))
  (when (cosmokit:is-nullable value)
    (return-from schema-simplify value))
  (case (schema-type schema)
    ((:object :dict)
     (let ((result '()))
       (loop for (key entry) on value by #'cddr
             do (let* ((inner (if (eq (schema-type schema) :object)
                                  (cosmokit:plist-value (schema-dict-entries schema) key)
                                  (schema-inner schema)))
                       (item (if inner (schema-simplify inner entry) nil)))
                  ;; A dict keeps every entry, having no declared key set to fall
                  ;; back on; an object drops one that reduced to nothing.
                  (when (or (eq (schema-type schema) :dict)
                            (not (cosmokit:is-nullable item)))
                    ;; PREPENDED and reversed at the end.  Appending inside the
                    ;; walk would copy the whole spine once per entry, which is
                    ;; quadratic in a value with many keys.
                    (setf result (list* item key result)))))
       (setf result (nreverse result))
       (if (cosmokit:deep-equal result (getf (schema-meta schema) :default)
                                (eq (schema-type schema) :dict))
           nil
           result)))
    ((:array :tuple)
     (coerce (loop for index from 0 below (length value)
                   for inner = (if (eq (schema-type schema) :array)
                                   (schema-inner schema)
                                   (nth index (schema-list schema)))
                   collect (if inner
                               (schema-simplify inner (aref value index))
                               (aref value index)))
             'vector))
    (:intersect
     ;; Every member simplifies the whole value and the last writer wins, which
     ;; is what Object.assign does in the original.
     (let ((result '()))
       (dolist (inner (schema-list schema))
         (loop for (key entry) on (schema-simplify inner value) by #'cddr
               do (setf result (plist-set result key entry))))
       result))
    (:union
     ;; Whichever member accepts the value decides how it simplifies, so the
     ;; search stops at the first that resolves.
     (dolist (inner (schema-list schema))
       (handler-case
           (progn (schema-resolve value inner '())
                  (return-from schema-simplify (schema-simplify inner value)))
         (error () nil)))
     value)
    (t value)))

;;; ---------------------------------------------------------------------------
;;; Localizing
;;; ---------------------------------------------------------------------------

(defun dollar-key-p (key)
  "Return T when KEY is one of the reserved `$`-prefixed message keys.

Those keys carry the message's own structure rather than a property's text, so
they are what the description walk drops."
  (and (symbolp key)
       (plusp (length (symbol-name key)))
       (char= #\$ (char (symbol-name key) 0))))

(defun message-inner (value)
  "Return the `$value` or `$inner` a locale message carries."
  (or (cosmokit:plist-value value :$value)
      (cosmokit:plist-value value :$inner)))

(defun extract-keys (data)
  "Return DATA's entries whose keys are not reserved.

Anything that is not a plist yields nothing.  The original would turn a string's
indices into keys there, an object no description ever has."
  (if (cosmokit:is-plain-object data)
      (cosmokit:filter-keys data
                            (lambda (key value)
                              (declare (ignore value))
                              (not (dollar-key-p key))))
      '()))

(defun merge-description (original messages)
  "Fold MESSAGES into ORIGINAL, giving each locale its text.

A locale's message may be a string or a plist carrying `$description` or `$desc`.
A string ORIGINAL becomes the default locale's text, which is what the empty key
stands for."
  (let ((result (if (stringp original) (list "" original) (copy-list original))))
    (loop for (locale value) on messages by #'cddr
          do (let ((description (or (cosmokit:plist-value value :$description)
                                    (cosmokit:plist-value value :$desc))))
               (cond (description
                      (setf result (plist-set result locale description)))
                     ((stringp value)
                      (setf result (plist-set result locale value))))))
    result))

(defun schema-i18n (schema messages)
  "Return a copy of SCHEMA carrying descriptions merged from MESSAGES.

MESSAGES is a plist of locale to message.  The schema's description becomes a
locale-keyed plist, and every nested schema is walked with the messages narrowed
to the part that concerns it: an object property takes its own key, an array
member its index, an inner schema the message's `$value` or `$inner`, and a dict's
key schema the `$key`."
  (let ((copy (schema-copy schema)))
    (let ((description (merge-description (getf (schema-meta copy) :description)
                                          messages)))
      (when description
        (setf (schema-meta copy) (plist-set (schema-meta copy) :description description))))
    (when (schema-dict-entries copy)
      (setf (schema-dict-entries copy)
            (cosmokit:value-map
             (schema-dict-entries copy)
             (lambda (inner key)
               (schema-i18n inner
                            (cosmokit:value-map
                             messages
                             (lambda (data locale)
                               (declare (ignore locale))
                               (or (let ((message (message-inner data)))
                                     (and message (cosmokit:plist-value message key)))
                                   (cosmokit:plist-value data key)))))))))
    (when (schema-list copy)
      (setf (schema-list copy)
            (loop for inner in (schema-list copy)
                  for index from 0
                  collect (schema-i18n
                           inner
                           (cosmokit:value-map
                            messages
                            (lambda (data locale)
                              (declare (ignore locale))
                              (let ((message (message-inner data)))
                                (cond ((data-array-p message) (aref message index))
                                      ((data-array-p data) (aref data index))
                                      (t (extract-keys data))))))))))
    (when (schema-inner copy)
      (setf (schema-inner copy)
            (schema-i18n (schema-inner copy)
                         (cosmokit:value-map
                          messages
                          (lambda (data locale)
                            (declare (ignore locale))
                            (or (message-inner data) (extract-keys data)))))))
    (when (schema-sk copy)
      (setf (schema-sk copy)
            (schema-i18n (schema-sk copy)
                         (cosmokit:value-map
                          messages
                          (lambda (data locale)
                            (declare (ignore locale))
                            (cosmokit:plist-value data :$key))))))
    copy))

;;; ---------------------------------------------------------------------------
;;; Serializing
;;; ---------------------------------------------------------------------------

(defvar *json-refs* nil
  "Non-NIL while SCHEMA-TO-JSON walks a graph.

The original keeps this on globalThis for the same purpose: the outermost schema
returns the table and every nested schema returns its own uid, so a node reachable
by two paths, or one that contains itself, is written once.")

(defun schema-data (schema)
  "SCHEMA's fields as a plist, with nested schemas reduced to their uid.

CALLBACK and CONSTRUCTOR render as text because a function does not survive being
written down.  The original leaves that to JSON.stringify, which silently drops a
function unless its `toJSON` was set, and sets one on these two so a callback
serializes as its source."
  (list :uid (schema-uid schema)
        :type (schema-type schema)
        :meta (cosmokit:clone (schema-meta schema))
        :skey (schema-field-ref (schema-sk schema))
        :inner (schema-field-ref (schema-inner schema))
        :list (mapcar #'schema-field-ref (schema-list schema))
        :dict (loop for (key inner) on (schema-dict-entries schema) by #'cddr
                    append (list key (schema-field-ref inner)))
        :bits (copy-list (schema-bits schema))
        :callback (and (schema-callback schema)
                       (princ-to-string (schema-callback schema)))
        :constructor (and (schema-constructor schema)
                          (constructor-name (schema-constructor schema)))
        :value (schema-value schema)
        :preserve (schema-preserve schema)))

(defun schema-field-ref (value)
  "VALUE as a serialized field: a schema becomes its uid, anything else stands."
  (if (schema-p value) (schema-to-json value) value))

(defun schema-to-json (schema)
  "Serialize SCHEMA into a uid and refs pair.

The result is (:UID n :REFS ((uid . data) ...)), where each refs entry describes
one node.  A nested schema appears in its parent's fields as its uid and its own
description sits in REFS, so a shared or recursive schema is written once.

The original hands the actual rendering to JSON.stringify and inspects the
result.  There is no JSON pass here, so what comes back is the structure that
pass would have produced."
  (if *json-refs*
      (let ((uid (schema-uid schema)))
        (unless (assoc uid *json-refs*)
          ;; The node is recorded before its fields are walked, so one that
          ;; contains itself finds its own uid already there and stops.
          ;; PREPENDED and reversed once at the outermost return, so the spine is
          ;; consed once per node rather than copied once per node.
          (push (cons uid nil) *json-refs*)
          (setf (cdr (assoc uid *json-refs*)) (schema-data schema)))
        uid)
      (let ((*json-refs* '()))
        (setf *json-refs* (list (cons (schema-uid schema) nil)))
        (setf (cdr (assoc (schema-uid schema) *json-refs*)) (schema-data schema))
        (list :uid (schema-uid schema) :refs (nreverse *json-refs*)))))
