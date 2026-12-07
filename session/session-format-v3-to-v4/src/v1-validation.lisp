;;;; validation.lisp --- the released-v2 logical validators
;;;;
;;;; Port of packages/session/session-format-v1-to-v2/src/validation.ts.
;;;;
;;;; A physical codec answers rows; this file decides whether the artifact those
;;;; rows add up to is one a current build may construct a Session from.  Three
;;;; questions are asked, in this order.  Is the header shaped the way the
;;;; released-v2 writer wrote it.  Is every event envelope in its own place in
;;;; the sequence, carrying only the members a released-v2 row may carry.  And
;;;; do the cross-event relationships hold, which the sibling v0-to-v1 package
;;;; answers, told here that a `assistant/attempt' is an extension step event and
;;;; that a title request's framed text was preserved rather than rewritten.
;;;;
;;;; The vocabulary policy is a parameter rather than a constant because a v2
;;;; artifact is read under two of them: a restored artifact is read against the
;;;; installed build's own event names, and a physical artifact is read without
;;;; interpreting event vocabulary at all.  An event name neither policy admits
;;;; is not damage: it is a log this build cannot interpret, and that is why such
;;;; a refusal is an unsupported migration rather than a malformed artifact.
;;;;
;;;; Differences from the original:
;;;;
;;;;   An event type is a keyword
;;;;     Upstream `typeof type === 'string'' is what admits a type.  Here a type
;;;;     is a keyword, so the admission is KEYWORDP; the message is kept as the
;;;;     original wrote it because it names the wire shape, not this port's.
;;;;   A header member name renders as the wire spells it
;;;;     The optional header loop names `parentSession' and `agentPreset', which
;;;;     are the wire's camelCase spellings rather than this port's downcased
;;;;     symbols; the two names are spelled literally here so a refusal reads the
;;;;     way the released log spells them.
;;;;   The installed vocabulary is a predicate
;;;;     `knownEventTypes' is a JavaScript Set and a predicate function here,
;;;;     called as (FUNCALL … TYPE) and answering T or NIL.  NIL stands for the
;;;;     absent Set of a vocabulary-neutral read.
;;;;   `isAbsolute' is this port's own path test
;;;;     Node's `path.isAbsolute' is EIKONAL.HARNESS.UTIL.HOME-PATHS:ABSOLUTE-PATH-P.
;;;;   `session/end-seed' is a JSON object check on the payload
;;;;     `data['inherited'] === true' is read from the nested object, which the
;;;;     original narrows with `releasedV2Record'; the same call is made here.
;;;;   `Object.hasOwn' is a plist walk
;;;;     Whether a member is present at all is %MEMBER-PRESENT-P.
;;;;   Extensions are a plist
;;;;     `RELEASED_V2_RELATIONSHIP_EXTENSIONS' is a plist handed to the sibling's
;;;;     relationship walk: `:STEP-EVENTS' names `assistant/attempt', and
;;;;     `:PRESERVED-SOURCE-TITLE-REQUEST-TEXT' is true.

(in-package #:eikonal.harness.session.session-format-v1-to-v2)

;;; ---------------------------------------------------------------------------
;;; The frozen member lists
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +header-required+ '(:version :id :created-at :is-seeded :delegation-depth)
  :test #'equalp
  :documentation "The logical header members the released-v2 writer always writes.")

(alexandria:define-constant +header-optional+ '(:cwd :parent-session :origin :agent-preset)
  :test #'equalp
  :documentation "The logical header members the released-v2 writer writes when it has them.")

(alexandria:define-constant +event-required+ '(:type :seq :time :data)
  :test #'equalp
  :documentation "The event envelope members every released-v2 row carries.")

(alexandria:define-constant +surface-event-types+ '(:user/message :assistant/message :tool/result)
  :test #'equalp
  :documentation "The event types a released-v2 surface reference may point back at.")

(alexandria:define-constant +surface-optional+ '(:ignorable :source-event-seqs :surface-op)
  :test #'equalp
  :documentation "The envelope members a surface event may add under the released-v2 layout.")

(alexandria:define-constant +log-optional+ '(:ignorable)
  :test #'equalp
  :documentation "The envelope members a non-surface event may add when the envelope is frozen.")

(alexandria:define-constant +released-v2-relationship-extensions+ (list :step-events (list :assistant/attempt)
        :preserved-source-title-request-text t)
  :test #'equalp
  :documentation "The later-generation roles the sibling relationship walk is told about.

`assistant/attempt' is an event this generation added, so it must sit inside the
current open step; and a v2 title request keeps its source-sequence text while
its references are remapped, so the walk does not re-derive that text.")

;;; ---------------------------------------------------------------------------
;;; The shared shape checks
;;; ---------------------------------------------------------------------------

(defun released-v2-record (value label)
  "Admit VALUE as one plain JSON object, and answer it."
  (unless (is-session-format-json-object value)
    (error 'session-format-error
           :message (format nil "~a must be an object" label)))
  value)

(defun assert-released-v2-keys (value required optional label)
  "Require every member in REQUIRED and no member outside REQUIRED and OPTIONAL.

LABEL names the subject in either refusal.  The missing member is reported before
the unexpected one, which is the order the original checks them in."
  (let ((missing (loop for key in required
                       unless (%member-present-p value key) return key)))
    (when missing
      (error 'session-format-error
             :message (format nil "~a lacks required field ~a" label (%member-name missing)))))
  (let ((unexpected (loop for tail on value by #'cddr
                          for key = (car tail)
                          unless (or (member key required :test #'eq)
                                     (member key optional :test #'eq))
                            return key)))
    (when unexpected
      (error 'session-format-error
             :message (format nil "~a has unexpected field ~a" label (%member-name unexpected)))))
  nil)

;;; ---------------------------------------------------------------------------
;;; The exact logical header
;;; ---------------------------------------------------------------------------

(defun assert-released-v2-header (header)
  "Validate the exact logical header written by released v2.

Every member is checked in the order the original checks it, because the first
refusal is the one a caller reads."
  (let* ((label "format v2 header")
         (record (released-v2-record header label)))
    (assert-released-v2-keys record +header-required+ +header-optional+ label)
    (unless (eql (getf record :version) 2)
      (error 'session-format-error :message "expected format v2 header"))
    (unless (stringp (getf record :id))
      (error 'session-format-error
             :message (format nil "~a id must be a string" label)))
    (session-format-count (getf record :created-at) (format nil "~a createdAt" label))
    (session-format-count (getf record :delegation-depth)
                          (format nil "~a delegationDepth" label))
    (let ((seeded (getf record :is-seeded)))
      (unless (or (eq seeded t) (null seeded))
        (error 'session-format-error
               :message (format nil "~a isSeeded must be boolean" label))))
    (let ((cwd (getf record :cwd)))
      (when (and (%member-present-p record :cwd)
                 (or (not (stringp cwd)) (not (absolute-path-p cwd))))
        (error 'session-format-error
               :message (format nil "~a cwd must be absolute" label))))
    ;; The two optional string members are named as the wire spells them, which
    ;; is the camelCase the original's key array holds.
    (dolist (entry '((:parent-session . "parentSession") (:agent-preset . "agentPreset")))
      (when (and (%member-present-p record (car entry))
                 (not (stringp (getf record (car entry)))))
        (error 'session-format-error
               :message (format nil "~a ~a must be a string" label (cdr entry)))))
    (when (and (%member-present-p record :origin)
               (not (eq (getf record :origin) :subagent)))
      (error 'session-format-error
             :message (format nil "~a origin must be \"subagent\"" label)))
    nil))

;;; ---------------------------------------------------------------------------
;;; The artifacts
;;; ---------------------------------------------------------------------------

(defun validate-released-v2-artifact (artifact mode &optional known-event-types
                                                            relationship-header-version)
  "Validate one released-v2 artifact under an explicit vocabulary policy.

MODE is `:CURRENT' or `:PHYSICAL'.  KNOWN-EVENT-TYPES is the installed vocabulary
as a predicate, or NIL for a read that has none to consult.  A physical read
leaves the event vocabulary opaque and skips the cross-event walk; a current read
requires every event name to be one the installed build knows or one the envelope
marks ignorable, and validates the relationships.  RELATIONSHIP-HEADER-VERSION is
the logical generation whose version-sensitive relationships are checked, and
defaults to the artifact's own header version."
  (let* ((header (getf artifact :header))
         (events (getf artifact :events))
         (inherited-event-count
           (session-format-count (getf artifact :inherited-event-count)
                                 "format v2 inherited event count")))
    (assert-released-v2-header header)
    (when (> inherited-event-count (length events))
      (error 'session-format-error
             :message "format v2 inherited event count exceeds its events"))
    (unless (eq (getf header :is-seeded) t)
      (unless (zerop inherited-event-count)
        (error 'session-format-error
               :message "unseeded format v2 Session has inherited events")))
    (let ((last-inherited-marker nil))
      (loop for index from 0 below (length events)
            do (let* ((event (aref events index))
                      (label (format nil "format v2 event ~d" index))
                      (record (released-v2-record event label))
                      (type (getf record :type)))
                 (unless (keywordp type)
                   (error 'session-format-error
                          :message (format nil "~a type must be a string" label)))
                 (let* ((disposition (released-v2-event-disposition type))
                        (installed (and known-event-types
                                        (funcall known-event-types type)))
                        (ignorable-unknown
                          (and (null disposition) (eq (getf record :ignorable) t))))
                   (when (and (eq mode :current)
                              (null disposition)
                              (not installed)
                              (not ignorable-unknown))
                     (error 'session-format-unsupported-migration-error
                            :message (format nil "format v2 contains unknown event type ~a at seq ~d"
                                             (%key-text type) index)))
                   (let ((optional (if (or (eq mode :physical) (null disposition))
                                       +surface-optional+
                                       (if (member type +surface-event-types+ :test #'eq)
                                           +surface-optional+
                                           +log-optional+))))
                     (assert-released-v2-keys record +event-required+ optional label))
                   (unless (eql (getf record :seq) index)
                     (error 'session-format-error
                            :message (format nil "~a is not dense" label)))
                   (session-format-safe-integer (getf record :time)
                                                (format nil "~a time" label))
                   (when (and (%member-present-p record :ignorable)
                              (not (eq (getf record :ignorable) t)))
                     (error 'session-format-error
                            :message (format nil "~a ignorable must be true when present" label)))
                   (when (eq type :session/end-seed)
                     (let ((data (released-v2-record (getf event :data)
                                                     (format nil "session/end-seed ~d data" index))))
                       (when (and (%member-present-p data :inherited)
                                  (eq (getf data :inherited) t))
                         (setf last-inherited-marker index)))))))
      (when (and (eq (getf header :is-seeded) t)
                 (not (eql last-inherited-marker inherited-event-count)))
        (error 'session-format-error
               :message "format v2 seeded header disagrees with its last inherited end-seed marker"))
      (when (and (not (eq (getf header :is-seeded) t)) last-inherited-marker)
        (error 'session-format-error
               :message "format v2 unseeded Session contains an inherited end-seed marker")))
    (when (eq mode :current)
      (let ((relationship-header (copy-list header)))
        (setf (getf relationship-header :version)
              (or relationship-header-version (getf header :version)))
        (assert-released-artifact-relationships
         (list :header relationship-header
               :inherited-event-count inherited-event-count
               :events events)
         +released-v2-relationship-extensions+)))
    nil))

(defun restore-released-v2-artifact (artifact known-event-types
                                     &optional relationship-header-version)
  "Restore v2 against the installed build's own event vocabulary.

KNOWN-EVENT-TYPES is the installed vocabulary as a predicate.  Payload additions
are not frozen here; an event the build knows is read by name, and an envelope
that carries an ignorable name the build does not know is retained, which is the
same safe extension the original admits.  RELATIONSHIP-HEADER-VERSION defaults to
the artifact's own.  The answer is ARTIFACT, the artifact this validated."
  (validate-released-v2-artifact artifact :current known-event-types
                                 relationship-header-version)
  artifact)

(defun assert-released-v2-physical-artifact (artifact)
  "Validate the released-v2 physical envelope without interpreting event vocabulary."
  (validate-released-v2-artifact artifact :physical))
