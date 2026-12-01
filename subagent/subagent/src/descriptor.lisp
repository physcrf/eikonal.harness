;;;; descriptor.lisp --- the durable subagent-child descriptor
;;;;
;;;; Port of `packages/subagent/subagent/src/descriptor.ts'.  The versioned,
;;;; model-hidden `subagent/descriptor' session event that identifies every
;;;; session-backed subagent and records whether it is one-shot or continuable.
;;;; Providers append it turn-enclosed in the child's initial turn.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The payload is a keyword-keyed plist
;;;;     The original's record is a JSON object with camelCase members; a durable
;;;;     value is a plist keyed by keyword kebab-case here, so the members are
;;;;     :VERSION :MODE :PROVIDER :LABEL and, for a continuable child,
;;;;     :AGENT-PROVIDER :AGENT-MODEL :AGENT-REASONING-EFFORT :PERSONA
;;;;     :TOOL-FILTER (itself :ALLOW and/or :DENY).  A refusal sentence names the
;;;;     field the way this port spells it.
;;;;   A record IS a JSON object
;;;;     `typeof value === \"object\" && value !== null && !Array.isArray(value)'
;;;;     is JSON-OBJECT-P, the one test this port spells an object with.
;;;;   An unknown version is `undefined', not a refusal
;;;;     A payload whose `version' is not the current one answers NIL, exactly as
;;;;     the original's `return undefined' does; only a malformed current-version
;;;;     payload raises a refusal, now DESCRIPTOR-ERROR.
;;;;   The input overloads collapse to one function
;;;;     TypeScript's two `snapshotSubagentDescriptor' overloads are a
;;;;     type-level distinction; the one function dispatches on MODE.
;;;;   `-0' is not a separate case
;;;;     See depth.lisp.  No member here compares against -0, so none is ported.

(in-package #:eikonal.harness.subagent.subagent)

(defconstant +subagent-descriptor-version+ 3
  "The current descriptor format version, stamped into every appended event.")

(alexandria:define-constant +descriptor-base-keys+ '(:version :mode :provider :label)
  :test #'equalp
  :documentation "The members every supported descriptor payload shares.")

(defparameter +one-shot-descriptor-keys+ +descriptor-base-keys+
  "The members a one-shot descriptor payload admits (the base set).")

(defparameter +continuable-descriptor-keys+
  (append +descriptor-base-keys+
          '(:agent-provider :agent-model :agent-reasoning-effort :persona :tool-filter
            :agent-preset))
  "The members a continuable descriptor payload admits.")

(alexandria:define-constant +tool-filter-keys+ '(:allow :deny)
  :test #'equalp
  :documentation "The members a persisted tool restriction admits.")

(defun %field-name (key)
  "KEY rendered the way this port spells a durable field name."
  (string-downcase (symbol-name key)))

(defun %assert-known-keys (value keys path)
  "Reject members of VALUE outside KEYS, naming PATH.

PATH is `payload' or `toolFilter'; the first stray member is reported, as the
original finds it."
  (let ((unknown (loop for (key nil) on value by #'cddr
                       unless (member key keys)
                         return key)))
    (when unknown
      (error 'descriptor-error
             :message (format nil
                              "persisted subagent descriptor ~a has unknown field \"~a\""
                              path (%field-name unknown))))))

(defun %optional-string (value key)
  "Read one optional string member KEY from a persisted descriptor VALUE."
  (if (not (member key value))
      nil
      (let ((field (getf value key)))
        (unless (stringp field)
          (error 'descriptor-error
                 :message (format nil "persisted subagent descriptor ~a must be a string"
                                  (%field-name key))))
        field)))

(defun %optional-string-array (value key)
  "Read one optional string-array member KEY from a persisted tool restriction VALUE."
  (if (not (member key value))
      nil
      (let ((field (getf value key)))
        (unless (and (vectorp field)
                     (every #'stringp field))
          (error 'descriptor-error
                 :message (format nil
                                  "persisted subagent descriptor toolFilter.~a must be an array of strings"
                                  (%field-name key))))
        (coerce field 'list))))

(defun %as-entries (value)
  "VALUE as a plist, answering the empty list for the JSON empty object.

`json-object-p' admits the marker this port spells an empty object with, which is
not a cons; every walk over a payload therefore goes through here, or a `{}'
payload would reach GETF and LOOP as a symbol."
  (if (eq value +empty-object+) '() value))

(defun parse-tool-filter (value)
  "Validate and reconstruct a persisted tool restriction.

Answers a plist with :ALLOW and/or :DENY; signals DESCRIPTOR-ERROR when VALUE is
not an object, declares a member outside the vocabulary, or declares neither
allow nor deny."
  (unless (json-object-p value)
    (error 'descriptor-error
           :message "persisted subagent descriptor toolFilter must be an object"))
  (let ((value (%as-entries value)))
    (%assert-known-keys value +tool-filter-keys+ "toolFilter")
    (let ((allow (%optional-string-array value :allow))
          (deny (%optional-string-array value :deny)))
      ;; Presence, not truth: `{allow: []}' is a stated, empty restriction (an
      ;; allow-list that permits nothing), and the original accepts it because its
      ;; reader asks `Object.hasOwn'.  Only a filter that states NEITHER member is
      ;; a refusal.
      (when (and (not (member :allow value)) (not (member :deny value)))
        (error 'descriptor-error
               :message "persisted subagent descriptor toolFilter must declare allow and/or deny"))
      (append (when (member :allow value) (list :allow allow))
              (when (member :deny value) (list :deny deny))))))

(defun parse-subagent-descriptor (value)
  "Validate one persisted descriptor payload for the current runtime.

Answers the descriptor plist, or NIL when the payload's version is not the
current one.  Signals DESCRIPTOR-ERROR when a current-version payload does not
match its complete declared schema."
  (unless (json-object-p value)
    (error 'descriptor-error
           :message "persisted subagent descriptor payload must be an object"))
  (let ((value (%as-entries value)))
   (let ((version (getf value :version)))
    ;; The original refuses only a non-number (`typeof version !== 'number'') and
    ;; then compares for equality, so an integral float is the current version and a
    ;; fractional one is simply "not this generation" rather than a malformed row.
    (unless (numberp version)
      (error 'descriptor-error
             :message "persisted subagent descriptor version must be a number"))
    (unless (and (realp version) (= version +subagent-descriptor-version+))
      (return-from parse-subagent-descriptor nil)))
   (let ((mode (getf value :mode)))
    (unless (member mode '(:one-shot :continuable))
      (error 'descriptor-error
             :message "persisted subagent descriptor mode must be \"one-shot\" or \"continuable\""))
    (%assert-known-keys value
                        (if (eq mode :one-shot)
                            +one-shot-descriptor-keys+
                            +continuable-descriptor-keys+)
                        "payload")
    (let ((provider (getf value :provider)))
      (unless (stringp provider)
        (error 'descriptor-error
               :message "persisted subagent descriptor provider must be a string"))
      (if (eq mode :one-shot)
          (let ((label (%optional-string value :label)))
            (append (list :version +subagent-descriptor-version+
                          :mode mode
                          :provider provider)
                    (when (member :label value) (list :label label))))
          (let ((label (getf value :label)))
            (unless (stringp label)
              (error 'descriptor-error
                     :message "persisted subagent descriptor label must be a string"))
            (let ((agent-provider (%optional-string value :agent-provider))
                  (agent-model (%optional-string value :agent-model))
                  (agent-reasoning-effort (%optional-string value :agent-reasoning-effort))
                  (persona (%optional-string value :persona))
                  (agent-preset (%optional-string value :agent-preset))
                  (tool-filter (when (member :tool-filter value)
                                 (parse-tool-filter (getf value :tool-filter)))))
              (append (list :version +subagent-descriptor-version+
                            :mode mode
                            :provider provider
                            :label label)
                      (when (member :agent-provider value) (list :agent-provider agent-provider))
                      (when (member :agent-model value) (list :agent-model agent-model))
                      (when (member :agent-reasoning-effort value)
                        (list :agent-reasoning-effort agent-reasoning-effort))
                      (when (member :persona value) (list :persona persona))
                      (when (member :agent-preset value) (list :agent-preset agent-preset))
                      (when (member :tool-filter value) (list :tool-filter tool-filter))))))))))

(defun snapshot-subagent-descriptor (input)
  "Validate and detach descriptor INPUT into the durable payload.

INPUT is a plist with :MODE, :PROVIDER, and the continuable composition members
the original's `SubagentDescriptorInput' carries.  The snapshot is taken through
the JSON boundary, so a member that is not losslessly JSON-serializable raises
DESCRIPTOR-ERROR before any Task or provider work begins."
  (let* ((mode (getf input :mode))
         (provider (getf input :provider))
         (candidate
           (if (eq mode :one-shot)
               (append (list :version +subagent-descriptor-version+
                             :mode mode
                             :provider provider)
                       (when (member :label input) (list :label (getf input :label))))
               (append (list :version +subagent-descriptor-version+
                             :mode mode
                             :provider provider
                             :label (getf input :label))
                       (when (member :agent-provider input)
                         (list :agent-provider (getf input :agent-provider)))
                       (when (member :agent-model input)
                         (list :agent-model (getf input :agent-model)))
                       (when (member :agent-reasoning-effort input)
                         (list :agent-reasoning-effort (getf input :agent-reasoning-effort)))
                       (when (member :persona input) (list :persona (getf input :persona)))
                       (when (member :agent-preset input)
                         (list :agent-preset (getf input :agent-preset)))
                       (when (member :tool-filter input) (list :tool-filter (getf input :tool-filter)))))))
    (multiple-value-bind (snapshot lossless) (snapshot-json-value candidate)
      (unless lossless
        (error 'descriptor-error
               :message "subagent descriptor is not losslessly JSON-serializable"))
      snapshot)))

(defun fold-subagent-descriptor (events)
  "Fold a persisted child log to its supported descriptor.

The first `subagent/descriptor' event is authoritative — the establishing
provider appends exactly one, so a later same-type event cannot rewrite the
declared composition.  Answers the descriptor, or NIL when the log has none or
its version is not the current one.  Signals DESCRIPTOR-ERROR for a
current-version payload that does not match its schema."
  (let ((event (find :subagent/descriptor events :key #'event-type)))
    (when event
      (parse-subagent-descriptor (event-data event)))))

;;; ---------------------------------------------------------------------------
;;; Reading one descriptor
;;; ---------------------------------------------------------------------------

(defun subagent-descriptor-mode (descriptor)
  "Whether DESCRIPTOR's child is a terminal one-shot run or a resumable conversation."
  (getf descriptor :mode))

(defun subagent-descriptor-provider (descriptor)
  "The provider name that established DESCRIPTOR's child."
  (getf descriptor :provider))

(defun subagent-descriptor-label-p (descriptor)
  "Whether DESCRIPTOR carries a durable creation label."
  (and (member :label descriptor) t))

(defun subagent-descriptor-label (descriptor)
  "DESCRIPTOR's durable creation label, or NIL when it carries none."
  (getf descriptor :label))

(defun subagent-descriptor-agent-provider (descriptor)
  "DESCRIPTOR's resolved child provider, or NIL."
  (getf descriptor :agent-provider))

(defun subagent-descriptor-agent-model (descriptor)
  "DESCRIPTOR's resolved child model, or NIL."
  (getf descriptor :agent-model))

(defun subagent-descriptor-agent-reasoning-effort (descriptor)
  "DESCRIPTOR's resolved child reasoning effort, or NIL."
  (getf descriptor :agent-reasoning-effort))

(defun subagent-descriptor-persona (descriptor)
  "DESCRIPTOR's per-child persona, or NIL."
  (getf descriptor :persona))

(defun subagent-descriptor-agent-preset (descriptor)
  "DESCRIPTOR's explicit agent preset, or NIL when the child inherited one."
  (getf descriptor :agent-preset))

(defun subagent-descriptor-tool-filter (descriptor)
  "DESCRIPTOR's child tool scoping, or NIL."
  (getf descriptor :tool-filter))
