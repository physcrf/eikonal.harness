;;;; validation.lisp --- the logical validators the released generations share
;;;;
;;;; Port of packages/session/session-format-v0-to-v1/src/validation.ts.
;;;;
;;;; A physical codec answers rows; this file decides whether the artifact those
;;;; rows add up to is one a current build may construct a Session from.  Three
;;;; questions are asked, and in this order.  Is the header shaped the way the
;;;; released generation wrote it.  Is every event envelope in its own place in
;;;; the sequence, carrying only the members a released row may carry.  And does
;;;; every payload of a known type mean what that type says it means, which is
;;;; the one question answered in `payload-validation.lisp'.
;;;;
;;;; The vocabulary policy is a parameter rather than a constant because the
;;;; released generations are read under two of them.  A v1 artifact is read
;;;; against the installed build's own event names, and a v0 artifact is read
;;;; under a migration that also admits the retired names it has to translate.
;;;; An event name that neither policy admits is not damage: it is a log this
;;;; build cannot interpret, and that is why such a refusal is an unsupported
;;;; migration rather than a malformed artifact.
;;;;
;;;; Differences from the original:
;;;;
;;;;   An event type is a keyword
;;;;     Upstream `typeof type === 'string'' is what admits a type, and the
;;;;     refusal it guards reads `type must be a string'.  Here a type is a
;;;;     keyword, so the admission is KEYWORDP: what the original asks is
;;;;     whether the value is a name this reader can look up, and a keyword is
;;;;     this port's only such name.  The message is kept as the original wrote
;;;;     it, because it names the wire shape and not this port's one.
;;;;   A rendered value is spelled the way the log spells it
;;;;     The four refusals that JSON.stringify a value render it with %KEY-TEXT,
;;;;     which spells a keyword by its downcased name in quotes — the same
;;;;     spelling EIKONAL.HARNESS.UTIL.JSON gives that value.  The one refusal whose member
;;;;     name is a runtime value renders it with %MEMBER-NAME, as every other
;;;;     key-list loop in this module does; the literal member names elsewhere
;;;;     are kept as the original wrote them.
;;;;   The installed vocabulary is a predicate
;;;;     `knownEventTypes' is a JavaScript Set and a predicate function here,
;;;;     called as (FUNCALL … TYPE) and answering T or NIL.  NIL stands for the
;;;;     absent Set of a vocabulary-neutral read.
;;;;   `isAbsolute' is this port's own path test
;;;;     Node's `path.isAbsolute' is EIKONAL.HARNESS.UTIL.HOME-PATHS:ABSOLUTE-PATH-P, which
;;;;     is the one place this port decides what an absolute path is.
;;;;   Unseeded is read as "not T"
;;;;     `artifact.header.isSeeded' is tested with `(not (eq … T))' rather than
;;;;     read as the boolean it is, because the artifact may be a caller's own
;;;;     and the member may be absent — absent and NIL both mean unseeded.  A
;;;;     JSON boolean is the same T or NIL here whether the artifact came from
;;;;     the codec or from a caller, so the admission below takes one shape.
;;;;   `Object.hasOwn' is a plist walk
;;;;     Whether a member is present at all is %MEMBER-PRESENT-P, because a
;;;;     plist answers NIL for a member that is present and false and for one
;;;;     that is absent alike.

(in-package #:eikonal.harness.session.session-format-v0-to-v1)

;;; ---------------------------------------------------------------------------
;;; The frozen member lists
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +header-required+ '(:version :id :created-at :is-seeded :delegation-depth)
  :test #'equalp
  :documentation "The logical header members every released generation wrote.")

(alexandria:define-constant +header-optional+ '(:cwd :parent-session :origin :agent-preset)
  :test #'equalp
  :documentation "The logical header members a released generation wrote when it had them.")

(alexandria:define-constant +event-required+ '(:type :seq :time :data)
  :test #'equalp
  :documentation "The event envelope members every released row carries.")

(alexandria:define-constant +surface-event-types+ '(:user/message :assistant/message :tool/result)
  :test #'equalp
  :documentation "The event types a released generation let a surface reference point back at.")

(alexandria:define-constant +surface-optional+ '(:ignorable :source-event-seqs :surface-op)
  :test #'equalp
  :documentation "The envelope members a surface event may add under the released layout.")

(alexandria:define-constant +log-optional+ '(:ignorable)
  :test #'equalp
  :documentation "The envelope members a non-surface event may add when the envelope is frozen.")

(alexandria:define-constant +legacy-source-types+ '(:steering/message :request/header-delta :mode/set
    :compact/start :compact/summary :compact/end :compact/prune)
  :test #'equalp
  :documentation "The retired event names a v0 migration translates, and only a v0 migration.")

;;; ---------------------------------------------------------------------------
;;; The shared logical header
;;; ---------------------------------------------------------------------------

(defun assert-released-session-format-header (header version)
  "Validate the logical header shared by released v0 and v1.

HEADER is a detached logical header and VERSION the exact expected generation.
Every member is checked in the order the original checks it, because the first
refusal is the one a caller reads."
  (let* ((label (format nil "format v~d header" version))
         (record (released-v0-record header label)))
    (assert-released-v0-keys record +header-required+ +header-optional+ label)
    (unless (eql (getf record :version) version)
      (error 'session-format-error
             :message (format nil "expected format v~d header" version)))
    (unless (stringp (getf record :id))
      (error 'session-format-error
             :message (format nil "~a id must be a string" label)))
    (session-format-count (getf record :created-at) (format nil "~a createdAt" label))
    ;; A JSON boolean is T or NIL here, and the member is required, so
    ;; ASSERT-RELEASED-V0-KEYS has already refused an absent one; what is tested
    ;; below is the original's `typeof … === "boolean"'.  JSON null is the symbol
    ;; NULL and is not a boolean, so it is refused as well.
    (let ((seeded (getf record :is-seeded)))
      (unless (or (eq seeded t) (null seeded))
        (error 'session-format-error
               :message (format nil "~a isSeeded must be a boolean" label))))
    (session-format-count (getf record :delegation-depth)
                          (format nil "~a delegationDepth" label))
    (dolist (key '(:cwd :parent-session :agent-preset))
      (when (and (%member-present-p record key) (not (stringp (getf record key))))
        (error 'session-format-error
               :message (format nil "~a ~a must be a string" label (%member-name key)))))
    (let ((cwd (getf record :cwd)))
      (when (and (stringp cwd) (not (absolute-path-p cwd)))
        (error 'session-format-error
               :message (format nil "~a cwd must be absolute" label))))
    (when (and (%member-present-p record :origin)
               (not (eq (getf record :origin) :subagent)))
      (error 'session-format-error
             :message (format nil "~a origin must be \"subagent\"" label)))
    nil))

(defun assert-released-v1-header (header)
  "Validate one released-v1 logical header.

V1 is the generation whose logical header is exactly the shared one, so this is
the shared validator with the generation fixed."
  (assert-released-session-format-header header 1))

;;; ---------------------------------------------------------------------------
;;; The artifacts
;;; ---------------------------------------------------------------------------

(defun restore-released-v1-artifact (artifact known-event-types)
  "Restore v1 against the installed build's own event vocabulary.

KNOWN-EVENT-TYPES is the installed vocabulary as a predicate, or NIL for a read
that has none to consult.  Payload additions are not frozen here, which is what
`vocabulary-neutral' means: an event of a name this build knows is read by name,
and the payload validator is left to the caller.  The answer is ARTIFACT, the
artifact this validated."
  (assert-released-v1-header (getf artifact :header))
  (assert-released-artifact-coordinates artifact nil known-event-types)
  artifact)

(defun assert-released-artifact-coordinates (artifact allow-legacy-steering
                                             &optional known-event-types
                                               vocabulary-neutral
                                               frozen-envelope)
  "Validate released-v0/v1 artifact coordinates under an explicit vocabulary policy.

ARTIFACT is the logical artifact to validate.  ALLOW-LEGACY-STEERING says whether
the retired steering event name is admitted, which only a v0 migration does.
KNOWN-EVENT-TYPES is the installed vocabulary as a predicate, when the read is
vocabulary-aware at all.  VOCABULARY-NEUTRAL says an unknown event name stays
opaque rather than refusing the artifact.  FROZEN-ENVELOPE says the envelopes
must already be frozen, which also makes the surface metadata checked here."
  (let ((events (getf artifact :events))
        (inherited-event-count
          (session-format-count (getf artifact :inherited-event-count)
                                "Session inheritedEventCount")))
    (when (> inherited-event-count (length events))
      (error 'session-format-error
             :message "Session inheritedEventCount exceeds its event count"))
    (when (and (not (eq (getf (getf artifact :header) :is-seeded) t))
               (not (zerop inherited-event-count)))
      (error 'session-format-error
             :message "unseeded Session inheritedEventCount must be 0"))
    (loop for index from 0 below (length events)
          do (let* ((label (format nil "Session event ~d" index))
                    (record (released-v0-record (aref events index) label))
                    (type (getf record :type)))
               (unless (keywordp type)
                 (error 'session-format-error
                        :message (format nil "~a type must be a string" label)))
               (let* ((disposition (released-v0-event-disposition type))
                      (legacy (and allow-legacy-steering
                                   (member type +legacy-source-types+ :test #'eq)))
                      (current-known (and known-event-types (funcall known-event-types type)))
                      (ignorable-current (and (not allow-legacy-steering)
                                              (not current-known)
                                              (eq (getf record :ignorable) t))))
                 (when (and (not current-known) (not legacy) (not ignorable-current)
                            (not vocabulary-neutral))
                   (if allow-legacy-steering
                       (error 'session-format-unsupported-migration-error
                              :message (format nil "format v0 contains unknown historical event type ~a at seq ~d; migration refuses unknown historical events even when ignorable"
                                               (%key-text type) index))
                       (error 'session-format-unsupported-migration-error
                              :message (format nil "format v1 contains unknown required event type ~a at seq ~d"
                                               (%key-text type) index))))
                 (let* ((surface (if disposition
                                     (member type +surface-event-types+ :test #'eq)
                                     (eq type :steering/message)))
                        (optional (if frozen-envelope
                                      (if surface +surface-optional+ +log-optional+)
                                      +surface-optional+)))
                   (assert-released-v0-keys record +event-required+ optional label)
                   (unless (eql (getf record :seq) index)
                     (error 'session-format-error
                            :message (format nil "~a has non-dense seq ~a" label
                                             (%key-text (getf record :seq)))))
                   (session-format-safe-integer (getf record :time)
                                                (format nil "~a time" label))
                   (when (and (%member-present-p record :ignorable)
                              (not (eq (getf record :ignorable) t)))
                     (error 'session-format-error
                            :message (format nil "~a ignorable must be true when present" label)))
                   (when (and frozen-envelope surface)
                     (assert-released-surface-metadata record index type
                                                       :allow-empty-assistant))))))
    nil))

(defun assert-released-surface-metadata (record seq type assistant-sources)
  "Validate shared-layout surface references for one released generation.

RECORD is the exact event envelope, SEQ the event position used for
earlier-reference checks, and TYPE the event type used in diagnostics.
ASSISTANT-SOURCES is `:ALLOW-EMPTY-ASSISTANT' or `:FORBID-ASSISTANT' and says
whether this generation admits empty Assistant chunk references."
  (let ((sources (getf record :source-event-seqs))
        (label (%event-label type seq)))
    (when (and (eq type :assistant/message)
               (%member-present-p record :source-event-seqs)
               (eq assistant-sources :forbid-assistant))
      (error 'session-format-error
             :message (format nil "assistant/message ~d retains obsolete chunk references" seq)))
    (when (%member-present-p record :source-event-seqs)
      (unless (%array-p sources)
        (error 'session-format-error
               :message (format nil "~a sourceEventSeqs must be an array" label)))
      (let ((seen (make-hash-table :test #'eql)))
        (loop for index from 0 below (length sources)
              for current = (session-format-count (aref sources index)
                                                  (format nil "~a sourceEventSeqs member" label))
              do (when (or (>= current seq) (gethash current seen))
                   (error 'session-format-error
                          :message (format nil "~a sourceEventSeqs must be unique earlier seqs"
                                           label)))
                 (setf (gethash current seen) t)))
      (when (and (zerop (length sources)) (not (eq type :assistant/message)))
        (error 'session-format-error
               :message (format nil "~a sourceEventSeqs must be non-empty" label))))
    (let ((operation (getf record :surface-op)))
      (when (and (%member-present-p record :surface-op)
                 (not (eq operation :append)))
        (let* ((operation-label (format nil "~a surfaceOp" label))
               (replacement (released-v0-record operation operation-label)))
          (assert-released-v0-keys replacement '(:op :start :end) nil operation-label)
          (unless (eq (getf replacement :op) :replace)
            (error 'session-format-error
                   :message (format nil "~a must replace" operation-label)))
          (let ((start (session-format-count (getf replacement :start)
                                             (format nil "~a surface start" label)))
                (end (session-format-count (getf replacement :end)
                                           (format nil "~a surface end" label))))
            (when (or (>= start seq) (>= end seq))
              (error 'session-format-error
                     :message (format nil "~a has an invalid surface replacement" label)))))))
    nil))

;;; ---------------------------------------------------------------------------
;;; One known payload
;;; ---------------------------------------------------------------------------

(defun assert-released-event-payload (event version)
  "Validate one exact known payload after legacy normalization.

EVENT is a known event to validate and VERSION the payload generation that
controls its versioned members.  The member inventory comes from the frozen
disposition table, so an event whose type the released format never wrote is
refused here the same way an unknown historical event is refused earlier."
  (let* ((type (getf event :type))
         (label (%event-label type (getf event :seq)))
         (disposition (released-v0-event-disposition type)))
    (unless disposition
      (error 'session-format-unsupported-migration-error
             :message (format nil "format v0 contains unknown historical event type ~a at seq ~a; migration refuses unknown historical events even when ignorable"
                              (%key-text type) (%key-text (getf event :seq)))))
    (let ((data (released-v0-record (getf event :data) (format nil "~a data" label))))
      (when (and (eq type :subagent/descriptor)
                 (not (eql (getf data :version) 3)))
        (let ((descriptor-version (session-format-count (getf data :version)
                                                        (format nil "~a version" label))))
          (when (eql version 0)
            (error 'session-format-unsupported-migration-error
                   :message (format nil "~a uses unsupported descriptor version ~d"
                                    label descriptor-version)))
          (return-from assert-released-event-payload nil)))
      (let ((optional (if (and (eql version 1)
                               (eq type :session-log-deepseek/delivery-accepted))
                          (append (getf disposition :optional)
                                  (list :session-format-version))
                          (getf disposition :optional))))
        (assert-released-v0-keys data (getf disposition :required) optional
                                 (format nil "~a data" label))
        (dolist (key (getf disposition :opaque))
          (when (and (%member-present-p data key)
                     (not (is-json-value (getf data key))))
            (error 'session-format-error
                   :message (format nil "~a opaque ~a is not lossless JSON"
                                    label (%member-name key)))))
        (assert-released-payload-semantics event version)))
    nil))
