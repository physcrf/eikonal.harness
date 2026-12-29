;;;; dsh-exchange.lisp --- the explicit dsh JSONL importer and exporter
;;;;
;;;; HN1.6 makes dsh JSONL an interchange format: the native store speaks v5 and
;;;; the released v0-to-v4 chain serves import.  The persistence read path already
;;;; migrates a dsh generation it finds in the store, but an explicit operation is
;;;; still needed for a file copied from another harness or for handing a native
;;;; session to an external dsh consumer.  These two functions are that operation.
;;;;
;;;; Import is strict and current: the header and every row go through the same
;;;; catalog restore the durable reader uses, with :validation :current, so a
;;;; successful import is a replayable v5 artifact.  An event type this build does
;;;; not declare is still refused unless the source marked it ignorable, exactly
;;;; as the native reader refuses it; the format exchange does not silently drop a
;;;; required event it cannot interpret.
;;;;
;;;; Export is deliberately lossy only in one documented way: a native-only event
;;;; type (one this build declares and the last dsh generation did not) is marked
;;;; ignorable so a dsh v4 reader can load the rest of the log, and every such row
;;;; is reported.  The caller may ask for a refusal instead.  The dsh v4 event
;;;; vocabulary below is captured from @deepseek-ai/dsh-session 0.4.0-rc.1
;;;; (src/known-event-types.ts), the last upstream generation this build ports;
;;;; it classifies export rows and is not used to validate native logs.
;;;;
;;;; Differences from the original:
;;;;
;;;;   No upstream counterpart
;;;;     dsh has a session-log downloader (`dsh-session-log-export') that streams a
;;;;     current log into a ZIP, but it has no importer/exporter for an older
;;;;     format and no notion of native-only rows.  This module exists because the
;;;;     native format moved to v5 while dsh stopped at v4.

(in-package #:eikonal.harness.native.session-persistence-jsonl)

;;; ---------------------------------------------------------------------------
;;; The last dsh generation's vocabulary
;;; ---------------------------------------------------------------------------

(defparameter +dsh-v4-event-types+
  (let ((table (make-hash-table :test #'eq)))
    (dolist (type '(:action-cards/decision
                    :agent-preset/selected
                    :agent/inbox/spliced
                    :approval/asked
                    :approval/decided
                    :approval/policy
                    :assistant/attempt
                    :assistant/message
                    :command/done
                    :command/run
                    :compaction/end
                    :compaction/prune
                    :compaction/start
                    :compaction/summary
                    :deliverables/presented
                    :developer/message
                    :environment/change
                    :feedback/message-delete
                    :feedback/message-put
                    :feedback/record
                    :goal/change
                    :hook/invoked
                    :hook/result
                    :image/offload
                    :job/registered
                    :job/settled
                    :llm/retry
                    :llm/retry-started
                    :model/selection
                    :permission/preset
                    :plan/mode
                    :request/context
                    :request/header
                    :sandbox/mode
                    :schedule/change
                    :session-log-deepseek/delivery-accepted
                    :session/end-seed
                    :session/title
                    :session/title-llm-request
                    :step/end
                    :step/start
                    :subagent/catalog
                    :subagent/descriptor
                    :subagent/model-selection-policy
                    :system/message
                    :team/member
                    :team/message/delivered
                    :team/message/queued
                    :team/mode
                    :team/task
                    :todo/write
                    :tool-workflow/agent-end
                    :tool-workflow/agent-start
                    :tool-workflow/run-end
                    :tool-workflow/run-start
                    :tool/call
                    :tool/ptc-dispatch
                    :tool/ptc-dispatch-start
                    :tool/result
                    :turn/end
                    :turn/start
                    :user/message
                    :web/deepseek-search-llm-request
                    :working-directory/change
                    :workspace-root/change
                    :workspace/changes))
      (setf (gethash type table) t))
    table)
  "The event vocabulary of the last dsh generation (0.4.0-rc.1).

Refreshed from `@deepseek-ai/dsh-session/src/known-event-types.ts' when an
external dsh consumer is pinned to a different build.  Only EXPORT uses it, to
tell a row dsh v4 understands from one it would have to skip.")

;;; ---------------------------------------------------------------------------
;;; Refusals
;;; ---------------------------------------------------------------------------

(define-condition dsh-session-export-error (jsonl-error)
  ((events :initarg :events :reader dsh-session-export-error-events))
  (:default-initargs :code :dsh-session-export)
  (:documentation
   "The explicit dsh v4 export refused native-only events.

EVENTS is the list of `(:seq N :type KEYWORD)' entries that prompted the
refusal, in log order.  The exporter's :NATIVE-EVENTS :REFUSE policy signals
this so the caller can report every offending row before choosing to mark them
ignorable instead."))

;;; ---------------------------------------------------------------------------
;;; Reading the JSONL text
;;; ---------------------------------------------------------------------------

(defun %dsh-exchange-text (source)
  "SOURCE as JSONL text.

SOURCE may be a string or an octet vector.  The octet path is the same UTF-8
decode the durable reader uses, so a file copied from disk and its text agree."
  (cond
    ((stringp source) source)
    ((vectorp source)
     (unless (every (lambda (item)
                      (and (integerp item) (<= 0 item 255)))
                    source)
       (error 'session-format-error
              :message "dsh session import source octets must each be in 0..255"))
     (%utf8 (coerce source '(simple-array (unsigned-byte 8) (*)))))
    (t
     (error 'session-format-error
            :message "dsh session import source must be JSONL text or an octet vector"))))

(defun %dsh-exchange-lines (text)
  "TEXT split into its JSONL records, with no empty record from the final newline.

An empty line between records is retained, so it fails parsing the same way a
corrupt durable row does rather than disappearing silently."
  (let ((length (length text))
        (lines '())
        (position 0))
    (loop for newline = (position #\Newline text :start position)
          while newline
          do (push (subseq text position newline) lines)
             (setf position (1+ newline)))
    (when (< position length)
      (push (subseq text position length) lines))
    (nreverse lines)))

(defun %dsh-exchange-json (line label)
  "LINE parsed and interned, or SESSION-LOG-CORRUPTION-ERROR naming LABEL."
  (let ((parsed :failed))
    (handler-case
        (setf parsed (%intern-json (json-parse line)))
      (error (condition)
        (error 'session-log-corruption-error
               :message (format nil "dsh session log: ~a is not valid JSON" label)
               :cause condition)))
    parsed))

(defun %dsh-exchange-header (line)
  "One parsed dsh session header, or a corruption refusal."
  (let ((header (%dsh-exchange-json line "header line")))
    (unless (json-object-p header)
      (error 'session-log-corruption-error
             :message "dsh session log: first line is not a JSON object"))
    (unless (eq (getf header :type) :session)
      (error 'session-log-corruption-error
             :message "dsh session log: first line is not a session header"))
    header))

;;; ---------------------------------------------------------------------------
;;; Explicit import
;;; ---------------------------------------------------------------------------

(defun import-dsh-session (source)
  "Import dsh JSONL SOURCE into a validated current (v5) logical artifact.

SOURCE is JSONL text or an octet vector, the header record first.  Every record
is decoded by the same catalog restore the durable reader uses, strict, and the
finished artifact is validated by the installed Session package.  An unknown
required event type is refused; an event marked ``ignorable'' is preserved.  A
future version is refused as unsupported by the catalog before any row is read.

Answers `(VALUES ARTIFACT SOURCE-VERSION)'.  ARTIFACT is the detached
`(:header H :inherited-event-count N :events #(…))' value, with a current
header; SOURCE-VERSION is the version the input stated, so a caller can report
what was migrated."
  (let* ((text (%dsh-exchange-text source))
         (lines (%dsh-exchange-lines text)))
    (when (null lines)
      (error 'session-format-error :message "dsh session log is empty"))
    (let* ((header (%dsh-exchange-header (first lines)))
           (source-version (getf header :version))
           (restore (session-format-catalog-create-restore
                     +session-format-catalog+ header
                     (list :recovery :strict :validation :current))))
      (loop for line in (rest lines)
            for number from 2
            do (let ((row (%dsh-exchange-json
                           line (format nil "event at line ~d" number))))
                 (session-format-restore-decode-row restore row)))
      (values (session-format-restore-finish restore)
              source-version))))

;;; ---------------------------------------------------------------------------
;;; Explicit export
;;; ---------------------------------------------------------------------------

(defun %dsh-native-only-event-p (event)
  "Whether EVENT's type is declared here but was unknown to dsh v4."
  (let ((type (getf event :type)))
    (and (gethash type +known-session-event-types+)
         (not (gethash type +dsh-v4-event-types+)))))

(defun %dsh-type-text (type)
  "TYPE named the way the JSONL wire spells it."
  (if (keywordp type)
      (string-downcase (symbol-name type))
      (princ-to-string type)))

(defun %dsh-exported-event (event mark-native-only)
  "EVENT ready for the v4 encoder, with the ignorable marker when requested.

MARK-NATIVE-ONLY adds `:ignorable t' to a native-only event that did not already
state it.  The source EVENT is never mutated."
  (if (and mark-native-only
           (%dsh-native-only-event-p event)
           (not (eq (getf event :ignorable) t)))
      (let ((copy (copy-list event)))
        (setf (getf copy :ignorable) t)
        copy)
      event))

(defun export-dsh-session (artifact &key (native-events :mark-ignorable) (redact t))
  "Export one current (v5) ARTIFACT as dsh v4 JSONL.

ARTIFACT is a detached current logical artifact, the value IMPORT-DSH-SESSION and
the catalog restore answer.  It is revalidated as current before anything is
written.  The result is the v4 header record and one v4 event record per row,
each newline terminated.

NATIVE-EVENTS selects what to do with a row whose type this build declares and
dsh v4 did not:

  :MARK-IGNORABLE  (default) mark the row ``ignorable'' so dsh can load the rest
                   of the log, and report every such row.
  :REFUSE          signal DSH-SESSION-EXPORT-ERROR listing them.

REDACT defaults to true and applies the same credential redaction the native
writer applies at its durable seam; the header's identity fields are skipped.

Answers `(VALUES TEXT REPORT)'.  REPORT is

  (:version 4
   :event-count N
   :native-events ((:seq N :type KEYWORD :marked-ignorable BOOLEAN) …)
   :native-event-types (KEYWORD …)
   :marked-ignorable (N …))

where NATIVE-EVENT-TYPES is sorted and MARKED-IGNORABLE names the rows this
export actually added the marker to (an already-ignorable native-only row is
reported but not marked again)."
  (unless (member native-events '(:mark-ignorable :refuse))
    (error 'session-format-error
           :message "export-dsh-session :native-events must be :mark-ignorable or :refuse"))
  (let* ((validated (restore-released-v5-artifact artifact +known-session-event-types+))
         (events (getf validated :events))
         (entries '())
         (types '())
         (marked '()))
    (loop for event across events
          for seq = (getf event :seq)
          when (%dsh-native-only-event-p event)
            do (let* ((type (getf event :type))
                      (already (eq (getf event :ignorable) t)))
                 (push (list :seq seq :type type :marked-ignorable (not already))
                       entries)
                 (unless (member type types :test #'eq)
                   (push type types))
                 (unless already
                   (push seq marked))))
    (setf entries (nreverse entries)
          types (sort types #'string< :key #'symbol-name)
          marked (sort marked #'<))
    (when (and (eq native-events :refuse) entries)
      (error 'dsh-session-export-error
             :events entries
             :message (format nil
                              "dsh v4 export refuses native-only events: ~{~a~^, ~}"
                              (loop for entry in entries
                                    collect (format nil "~a at seq ~d"
                                                    (%dsh-type-text (getf entry :type))
                                                    (getf entry :seq))))))
    (let* ((header (copy-list (getf validated :header)))
           (physical-header
             (progn
               (setf (getf header :version) 4)
               (funcall (session-format-current-encoder-encode-header
                         released-v4-session-format-encoder)
                        header
                        (getf validated :inherited-event-count))))
           (header-value (if redact
                             (redact-json-value
                              physical-header
                              :skip-keys '(:type :version :id :created-at
                                           :is-seeded :delegation-depth
                                           :parent-session))
                             physical-header))
           (text
             (with-output-to-string (out)
               (write-string (json-stringify header-value) out)
               (write-char #\Newline out)
               (loop for event across events
                     for exported = (%dsh-exported-event
                                     event (eq native-events :mark-ignorable))
                     do (let* ((physical
                                 (funcall (session-format-current-encoder-encode-event
                                           released-v4-session-format-encoder)
                                          exported))
                               (value (if redact
                                          (redact-json-value physical)
                                          physical)))
                          (write-string (json-stringify value) out)
                          (write-char #\Newline out))))))
      (values text
              (list :version 4
                    :event-count (length events)
                    :native-events entries
                    :native-event-types types
                    :marked-ignorable marked)))))
