;;;; validation.lisp --- native V4 headers, artifacts, and delivery generations
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/validation.ts.
;;;;
;;;; Three admissions: an exact V4 header, a complete detached V4 artifact
;;;; (inheritance cut, event vocabulary, native message passes, inherited marker),
;;;; and one delivery-accepted generation.  The artifact restore is what the
;;;; released V4 reader runs before a Session adopts a log restored from disk.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Header members are kebab keywords
;;;;     `createdAt' is :CREATED-AT and `parentSession' is :PARENT-SESSION; the
;;;;     message names the kebab field because that is what this port's headers
;;;;     carry.
;;;;   `Object.hasOwn' is a plist walk and `isAbsolute' is the port's own test
;;;;     An explicit NIL `cwd' is absent here rather than a non-string, which is
;;;;     the collapse the original's `undefined' check has.
;;;;   The event vocabulary is a keyword set
;;;;     Membership and the unknown-type diagnostic render through %TYPE-TEXT.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

(alexandria:define-constant +v4-required-header-fields+ '(:version :id :created-at :is-seeded :delegation-depth)
  :test #'equalp)

(defparameter +v4-allowed-header-fields+
  (append +v4-required-header-fields+
          '(:cwd :parent-session :origin :agent-preset)))

(defun %assert-released-header (header version)
  "Validate HEADER as the exact native logical header of VERSION.

V4 and V5 share one header shape; only the version and the generation named in
the diagnostic differ."
  (let ((label (format nil "format v~d" version)))
    (unless (and (is-session-format-json-object header)
                 (eql (%field header :version) version))
      (error 'session-format-error
             :message (format nil "expected ~a header" label)))
    (dolist (field +v4-required-header-fields+)
      (unless (%member-present-p header field)
        (error 'session-format-error
               :message (format nil "~a header lacks required field ~a"
                                label
                                (%text field)))))
    (dolist (field (%object-keys header))
      (unless (member field +v4-allowed-header-fields+ :test #'eq)
        (error 'session-format-error
               :message (format nil "~a header has unexpected field ~a"
                                label
                                (%text field)))))
    (unless (stringp (%field header :id))
      (error 'session-format-error
             :message (format nil "~a header id must be a string" label)))
    (session-format-count (%field header :created-at)
                          (format nil "~a header createdAt" label))
    (session-format-count (%field header :delegation-depth)
                          (format nil "~a header delegationDepth" label))
    (let ((seeded (%field header :is-seeded)))
      (unless (or (eq seeded t) (eq seeded nil))
        (error 'session-format-error
               :message (format nil "~a header isSeeded must be boolean" label))))
    (when (%member-present-p header :cwd)
      (let ((cwd (%field header :cwd)))
        (unless (and (stringp cwd) (eikonal.harness.util.home-paths:absolute-path-p cwd))
          (error 'session-format-error
                 :message (format nil "~a header cwd must be absolute" label)))))
    (dolist (field '(:parent-session :agent-preset))
      (when (%member-present-p header field)
        (unless (stringp (%field header field))
          (error 'session-format-error
                 :message (format nil "~a header ~a must be a string"
                                  label
                                  (%text field))))))
    (when (%member-present-p header :origin)
      (unless (eq (%field header :origin) :subagent)
        (error 'session-format-error
               :message (format nil "~a header origin must be \"subagent\"" label))))
    header))

(defun assert-released-v4-header (header)
  "Validate HEADER as the exact native V4 logical header."
  (%assert-released-header header 4))

(defun assert-released-v5-header (header)
  "Validate HEADER as the exact native V5 logical header.

V5 is the first native generation; its header shape is the last dsh one's."
  (%assert-released-header header 5))

;;; ---------------------------------------------------------------------------
;;; Artifacts
;;; ---------------------------------------------------------------------------

(defun %inherited-marker-p (event)
  "Whether EVENT is an inherited `session/end-seed' marker."
  (let ((data (%field event :data)))
    (and (eq (%field event :type) :session/end-seed)
         (is-session-format-json-object data)
         (eq (%field data :inherited) t))))

(defun %restore-released-artifact (artifact known-event-types version)
  "Validate ARTIFACT as a complete detached native artifact of VERSION.

KNOWN-EVENT-TYPES is the installed reader's vocabulary: an event outside it must
be marked ignorable.  Answers the same artifact."
  (let ((label (format nil "format v~d" version)))
    (%assert-released-header (%field artifact :header) version)
    (let* ((events (%field artifact :events))
           (cut (session-format-count (%field artifact :inherited-event-count)
                                      (format nil "~a inherited event count" label)))
           (seeded (eq (%field (%field artifact :header) :is-seeded) t)))
      (when (> cut (length events))
        (error 'session-format-error
               :message (format nil "~a inherited event count exceeds its events" label)))
      (when (and (not seeded) (/= cut 0))
        (error 'session-format-error
               :message (format nil "unseeded ~a Session has inherited events" label)))
      (let ((marker nil))
        (loop for index below (length events)
              for event = (aref events index)
              for type = (%field event :type)
              do (unless (or (gethash type known-event-types)
                             (eq (%field event :ignorable) t))
                   (error 'session-format-unsupported-migration-error
                          :message (format nil
                                           "~a contains unknown event type \"~a\" at seq ~d"
                                           label (%type-text type) index)))
                 (unless (eql (%field event :seq) index)
                   (error 'session-format-error
                          :message (format nil "~a event ~d is not dense" label index)))
                 (when (gethash type known-event-types)
                   (assert-v4-retired-syntax event)
                   (assert-v4-system-message-fields event)
                   (assert-v4-tool-result-message event)
                   (assert-v4-fork-result event)
                   (when (%inherited-marker-p event)
                     (setf marker index))))
        (when (and seeded (not (eql marker cut)))
          (error 'session-format-error
                 :message (format nil
                                  "~a seeded header disagrees with its last inherited end-seed marker"
                                  label)))
        (when (and (not seeded) marker)
          (error 'session-format-error
                 :message (format nil
                                  "unseeded ~a Session contains an inherited end-seed marker"
                                  label))))
      (%assert-released-relationships artifact known-event-types version)
      artifact)))

(defun restore-released-v4-artifact (artifact known-event-types)
  "Validate ARTIFACT as a complete detached native V4 artifact.

KNOWN-EVENT-TYPES is the installed reader's vocabulary: an event outside it must
be marked ignorable.  Answers the same artifact."
  (%restore-released-artifact artifact known-event-types 4))

(defun restore-released-v5-artifact (artifact known-event-types)
  "Validate ARTIFACT as a complete detached native V5 artifact.

V5 replaces the last dsh generation's event semantics only through the installed
vocabulary; the artifact is admitted by the same shape checks as V4."
  (%restore-released-artifact artifact known-event-types 5))

;;; ---------------------------------------------------------------------------
;;; Delivery generations
;;; ---------------------------------------------------------------------------

(defun validate-delivery-accepted (event current-version)
  "The active generation's nonempty Session id, or NIL for another event.

CURRENT-VERSION is the generation whose watermark coordinates are active; a marker
for another generation is admitted but answers nothing."
  (unless (eq (%field event :type) :session-log-deepseek/delivery-accepted)
    (return-from validate-delivery-accepted nil))
  (let ((data (%field event :data)))
    (unless (is-session-format-json-object data)
      (error 'session-format-error
             :message "delivery-accepted data must be an object"))
    (let ((version (session-format-count
                    (if (%member-present-p data :session-format-version)
                        (%field data :session-format-version)
                        0)
                    "delivery sessionFormatVersion")))
      (if (not (eql version current-version))
          nil
          (let ((through (session-format-count (%field data :through-seq)
                                               "delivery throughSeq"))
                (id (%field data :session-id)))
            (when (>= through (%field event :seq))
              (error 'session-format-error
                     :message "delivery throughSeq must precede its marker"))
            (unless (and (stringp id) (plusp (length id)))
              (error 'session-format-error
                     :message "delivery requires a nonempty Session id"))
            id)))))

;;; ---------------------------------------------------------------------------
;;; The relationship walk
;;; ---------------------------------------------------------------------------

(defun %assert-released-relationships (artifact known-event-types version)
  "Validate native developer fields, message sources, catalog facts, and delivery
ownership, then the lifecycle state machine."
  (let ((events (%field artifact :events))
        (header (%field artifact :header))
        (cut (%field artifact :inherited-event-count))
        (ids (make-hash-table :test #'equal)))
    (loop for index below (length events)
          for event = (aref events index)
          for type = (%field event :type)
          when (gethash type known-event-types)
            do (assert-v4-developer-data event)
               (assert-v4-message-sources event)
               (let ((delivery (validate-delivery-accepted event version)))
                 (when (and delivery
                            (not (and (%member-present-p header :parent-session)
                                      (< (%field event :seq) cut)))
                            (not (equal delivery (%field header :id))))
                   (error 'session-format-error
                          :message "current-generation delivery marker names the wrong Session")))
               (when (and (eq type :subagent/catalog)
                          (>= (%field event :seq) cut))
                 (let* ((fact (catalog-fact (%field event :data)))
                        (id (%field fact :child-id)))
                   (when (gethash id ids)
                     (error 'session-format-error
                            :message (format nil "duplicate catalog child ~a" id)))
                   (setf (gethash id ids) t))))
    (assert-v4-lifecycle-relationships artifact known-event-types)
    nil))

(defun assert-released-v4-relationships (artifact known-event-types)
  "Validate ARTIFACT's V4 relationships, delivery ownership, and lifecycle."
  (%assert-released-relationships artifact known-event-types 4))

(defun assert-released-v5-relationships (artifact known-event-types)
  "Validate ARTIFACT's V5 relationships, delivery ownership, and lifecycle."
  (%assert-released-relationships artifact known-event-types 5))
