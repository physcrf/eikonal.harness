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

(defun assert-released-v4-header (header)
  "Validate HEADER as the exact native V4 logical header."
  (unless (and (is-session-format-json-object header)
               (eql (%field header :version) 4))
    (error 'session-format-error :message "expected format v4 header"))
  (dolist (field +v4-required-header-fields+)
    (unless (%member-present-p header field)
      (error 'session-format-error
             :message (format nil "format v4 header lacks required field ~a"
                              (%text field)))))
  (dolist (field (%object-keys header))
    (unless (member field +v4-allowed-header-fields+ :test #'eq)
      (error 'session-format-error
             :message (format nil "format v4 header has unexpected field ~a"
                              (%text field)))))
  (unless (stringp (%field header :id))
    (error 'session-format-error
           :message "format v4 header id must be a string"))
  (session-format-count (%field header :created-at)
                        "format v4 header createdAt")
  (session-format-count (%field header :delegation-depth)
                        "format v4 header delegationDepth")
  (let ((seeded (%field header :is-seeded)))
    (unless (or (eq seeded t) (eq seeded nil))
      (error 'session-format-error
             :message "format v4 header isSeeded must be boolean")))
  (when (%member-present-p header :cwd)
    (let ((cwd (%field header :cwd)))
      (unless (and (stringp cwd) (eikonal.harness.util.home-paths:absolute-path-p cwd))
        (error 'session-format-error
               :message "format v4 header cwd must be absolute"))))
  (dolist (field '(:parent-session :agent-preset))
    (when (%member-present-p header field)
      (unless (stringp (%field header field))
        (error 'session-format-error
               :message (format nil "format v4 header ~a must be a string"
                                (%text field))))))
  (when (%member-present-p header :origin)
    (unless (eq (%field header :origin) :subagent)
      (error 'session-format-error
             :message "format v4 header origin must be \"subagent\"")))
  header)

;;; ---------------------------------------------------------------------------
;;; Artifacts
;;; ---------------------------------------------------------------------------

(defun %v4-inherited-marker-p (event)
  "Whether EVENT is an inherited `session/end-seed' marker."
  (let ((data (%field event :data)))
    (and (eq (%field event :type) :session/end-seed)
         (is-session-format-json-object data)
         (eq (%field data :inherited) t))))

(defun restore-released-v4-artifact (artifact known-event-types)
  "Validate ARTIFACT as a complete detached native V4 artifact.

KNOWN-EVENT-TYPES is the installed reader's vocabulary: an event outside it must
be marked ignorable.  Answers the same artifact."
  (assert-released-v4-header (%field artifact :header))
  (let* ((events (%field artifact :events))
         (cut (session-format-count (%field artifact :inherited-event-count)
                                    "format v4 inherited event count"))
         (seeded (eq (%field (%field artifact :header) :is-seeded) t)))
    (when (> cut (length events))
      (error 'session-format-error
             :message "format v4 inherited event count exceeds its events"))
    (when (and (not seeded) (/= cut 0))
      (error 'session-format-error
             :message "unseeded format v4 Session has inherited events"))
    (let ((marker nil))
      (loop for index below (length events)
            for event = (aref events index)
            for type = (%field event :type)
            do (unless (or (gethash type known-event-types)
                           (eq (%field event :ignorable) t))
                 (error 'session-format-unsupported-migration-error
                        :message (format nil
                                         "format v4 contains unknown event type \"~a\" at seq ~d"
                                         (%type-text type) index)))
               (unless (eql (%field event :seq) index)
                 (error 'session-format-error
                        :message (format nil "format v4 event ~d is not dense" index)))
               (when (gethash type known-event-types)
                 (assert-v4-retired-syntax event)
                 (assert-v4-system-message-fields event)
                 (assert-v4-tool-result-message event)
                 (assert-v4-fork-result event)
                 (when (%v4-inherited-marker-p event)
                   (setf marker index))))
      (when (and seeded (not (eql marker cut)))
        (error 'session-format-error
               :message
               "format v4 seeded header disagrees with its last inherited end-seed marker"))
      (when (and (not seeded) marker)
        (error 'session-format-error
               :message "format v4 unseeded Session contains an inherited end-seed marker")))
    (assert-released-v4-relationships artifact known-event-types)
    artifact))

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

(defun assert-released-v4-relationships (artifact known-event-types)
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
               (let ((delivery (validate-delivery-accepted event 4)))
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
