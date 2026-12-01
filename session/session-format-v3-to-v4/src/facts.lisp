;;;; facts.lisp --- historical child identity reduced to a parent's catalog fact
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/facts.ts.
;;;;
;;;; V4 completes a parent's child catalog from evidence a historical child's own
;;;; log carries: its identity, creation time, and own `subagent/descriptor' rows.
;;;; This module validates that evidence and projects the discovery fields a
;;;; catalog row states, without interpreting any extension a descriptor carries.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Members are kebab keywords and modes are keywords
;;;;     A descriptor's `provider'/`mode'/`label' are :PROVIDER/:MODE/:LABEL, and
;;;;     the mode vocabulary is :CONTINUABLE/:ONE-SHOT/:EXTERNAL/:UNKNOWN.
;;;;   An artifact is a plist
;;;;     `(:header :inherited-event-count :events)' is the shape the format seam
;;;;     already uses, so no artifact class is introduced.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(alexandria:define-constant +catalog-subject+ "subagent/catalog"
  :test #'equalp)

(defun %catalog-refuse (message)
  "Refuse a catalog fact or its evidence with MESSAGE."
  (error 'session-format-unsupported-migration-error :message message))

(defun %catalog-object (value subject)
  "VALUE admitted as an object, naming SUBJECT."
  (unless (is-session-format-json-object value)
    (error 'session-format-error
           :message (format nil "~a requires a supported versioned catalog fact"
                            subject)))
  value)

(defun catalog-fact (value &optional (subject +catalog-subject+))
  "VALUE admitted as a supported versioned catalog fact.

A fact states a version (0, 1, or 2), a child id, a mode, and a creation time;
version 2 is the external shape and only it may say `external', while a version 0
fact cannot say `unknown' and a continuable one must name its label."
  (%catalog-object value subject)
  (let ((version (%field value :version))
        (child-id (%field value :child-id))
        (mode (%field value :mode))
        (label (%field value :label)))
    (unless (and (member version '(0 1 2) :test #'eql)
                 (stringp child-id)
                 (member mode '(:continuable :one-shot :external :unknown) :test #'eq)
                 (eql (eql version 2) (eq mode :external))
                 (not (and (eql version 0) (eq mode :unknown)))
                 (or (not (eq mode :continuable)) (stringp label))
                 (or (not (%member-present-p value :label)) (stringp label)))
      (error 'session-format-error
             :message (format nil "~a requires a supported versioned catalog fact"
                              subject)))
    (session-format-count (%field value :child-created-at)
                          "catalog child creation time")
    value))

(defun child-catalog-subject (source)
  "SOURCE's child identity, with its raw log path when persistence supplied one."
  (let ((path (%field source :source-path)))
    (format nil "Session ~a~a" (%field source :child-id)
            (if (stringp path)
                (format nil " (raw log: ~a)" path)
                ""))))

(defun child-catalog-source (value)
  "VALUE admitted as supplemental historical child evidence.

The descriptor's meaning is deferred until the parent membership is known, so only
the identity's presence and the two counts are validated here."
  (unless (and (is-session-format-json-object value)
               (stringp (%field value :child-id))
               (%member-present-p value :descriptor))
    (%catalog-refuse
     "catalog migration requires historical child identity and descriptor evidence"))
  (session-format-count (%field value :child-created-at)
                        "catalog child creation time")
  (session-format-count (%field value :descriptor-count)
                        "child descriptor count")
  value)

(defun child-catalog-fact (source)
  "The catalog fact SOURCE's own descriptor supports, or NIL.

Exactly one descriptor of a known version is required; anything else means the
child contributed no discovery fact.  A known descriptor with an invalid provider
or mode refuses with the child's identity in the sentence."
  (let* ((id (%field source :child-id))
         (descriptor (%field source :descriptor))
         (count (%field source :descriptor-count))
         (version (and (is-session-format-json-object descriptor)
                       (%field descriptor :version)))
         (known (and (member version '(1 2 3) :test #'eql) t)))
    (if (not (and (eql count 1) known))
        nil
        (let ((subject (child-catalog-subject source)))
          (unless (stringp (%field descriptor :provider))
            (%catalog-refuse
             (format nil "~a has an invalid subagent descriptor provider" subject)))
          (let ((mode (%field descriptor :mode)))
            (unless (or (eql version 1)
                        (member mode '(:continuable :one-shot) :test #'eq))
              (%catalog-refuse
               (format nil "~a has an invalid subagent descriptor mode" subject))))
          (catalog-fact
           (append (list :version 0 :child-id id
                         :child-created-at (%field source :child-created-at)
                         ;; V1 described only continuable children and carried no mode.
                         :mode (if (eql version 1)
                                   :continuable
                                   (%field descriptor :mode)))
                   (when (%member-present-p descriptor :label)
                     (list :label (%field descriptor :label))))
           subject)))))

(defun historical-child-catalog-source (artifact)
  "ARTIFACT's own descriptor evidence, reduced to the fields a parent catalog needs.

The child must be a `subagent' with a direct parent; its own descriptors are the
rows at or after its inherited cut.  Answers the validated evidence."
  (let ((header (%field artifact :header)))
    (unless (and (eq (%field header :origin) :subagent)
                 (%member-present-p header :parent-session))
      (%catalog-refuse
       "catalog migration requires a subagent child with a direct parent"))
    (let* ((cut (%field artifact :inherited-event-count))
           (events (%field artifact :events))
           (descriptors
             (loop for index below (length events)
                   for event = (aref events index)
                   when (and (eq (%field event :type) :subagent/descriptor)
                             (>= (%field event :seq) cut))
                     collect event))
           (first (%field (first descriptors) :data))
           (source (list :child-id (%field header :id)
                         :child-created-at (%field header :created-at)
                         :descriptor-count (length descriptors)
                         :descriptor (if descriptors first nil))))
      (child-catalog-fact source)
      source)))
