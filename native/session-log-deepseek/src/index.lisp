;;;; index.lisp --- incremental session-log contribution for DeepSeek requests
;;;;
;;;; Port of packages/session/session-log-deepseek/src/index.ts.
;;;;
;;;; One provider owns the top-level `dsh_session_log' field of an official
;;;; DeepSeek request.  It folds the session's own acceptance watermarks to find
;;;; the highest sequence a previous delivery was confirmed through, then
;;;; contributes every canonical event after it as a raw-number wire suffix.  The
;;;; commit appends one more acceptance event, so the watermark lives in the
;;;; canonical log and a restart needs no second store.
;;;;
;;;; Shapes, which TYPES.TS upstream declares:
;;;;
;;;;   wire header   ("version" N "id" "…" "createdAt" N
;;;;                   ["cwd" "…"] ["parentSession" "…"] ["seedLength" N]
;;;;                   ["origin" "subagent"] ["delegationDepth" N]
;;;;                   ["agentPreset" "…"])
;;;;   wire event    ("type" "…" "seq" N "time" N "data" JSON
;;;;                   ["ignorable" T] ["surfaceOp" "append" | ("op" "replace"
;;;;                   "startSeq" N "endSeq" N)] ["sourceEventSeqs" #(N …)])
;;;;   request       (:body PLIST [:session-id "…"] :signal ABORT-SIGNAL)
;;;;   answer        (:value JSON [:accept FUNCTION])
;;;;
;;;; The wire objects are keyed by STRINGS, because their keys are the exact
;;;; JSON property names a provider receives and the names are camelCase, which a
;;;; keyword would downcase into hyphens.  The acceptance payload inside the
;;;; canonical log is read with keyword keys instead, because the session's own
;;;; readers and the durable-log reader both intern member names that way.
;;;;
;;;; Seven differences from the original:
;;;;
;;;;   The acceptance fold cache is an EQ weak table
;;;;     The original keys a JavaScript `WeakMap' by the Session object.  The
;;;;     port uses `(make-hash-table :test 'eq :weakness :key)', which is the
;;;;     same cache: a session the caller drops stops pinning its fold, and the
;;;;     fold records how many events were already scanned so an unchanged log is
;;;;     read no further.
;;;;
;;;;   Negative zero has no counterpart
;;;;     `Object.is(acceptedFormatVersion, -0)' refuses the JavaScript negative
;;;;     zero, which is a real float distinct from `0'.  A Common Lisp integer
;;;;     has no negative zero, and the safe-integer admission below refuses every
;;;;     float, so the clause has nothing to add here.
;;;;
;;;;   `session.seq' is SESSION-NEXT-SEQ
;;;;     The original reads the log length through the `seq' getter.  The port
;;;;     spells that length SESSION-NEXT-SEQ, which is documented as the sequence
;;;;     the next append will get — the same number.
;;;;;
;;;;   `snapshotEvents(offset)' is SESSION-EVENTS with its start
;;;;     The original's reader takes an inclusive start offset; the port's takes
;;;;     the same inclusive start as its optional second argument.
;;;;
;;;;   The acceptance payload is read with keyword keys
;;;;     `event.data.sessionFormatVersion' is `(GETF DATA :SESSION-FORMAT-VERSION)'
;;;;     here, and JSON null is the symbol NULL, which `?? 0' treats as absent
;;;;     exactly as it treats a missing member.
;;;;
;;;;   The provider is registered through an explicit reading context
;;;;     `ctx.deepseekLlmApiExtensions.register(...)' reads `this.ctx', which
;;;;     Cordis' traceable proxy rebinds to the caller.  There is no proxy here,
;;;;     so the registration context is a constructor argument and the
;;;;     registration is an effect of that context's fiber.
;;;;
;;;;   The plugin tail is a native service
;;;;     `defplugin-class' with an `:inject' list and a `CONFIG' validator becomes
;;;;     SESSION-LOG-DEEPSEEK-SERVICE: the session store is a constructor
;;;;     argument and the registration context is the instance's own slot, so no
;;;;     body resolves a service through `cordis:context-get'.  ACTIVATE
;;;;     registers the field and keeps its disposer; DEACTIVATE withdraws it.
;;;;
;;;;   The configuration is resolved by the service, not by the plugin channel
;;;;     `defplugin-class :config' ran VALIDATE-CONFIG before activation and
;;;;     handed the body the schema's output, so an omitted `enabled' arrived as
;;;;     true.  With no plugin channel here, RESOLVE-SESSION-LOG-DEEPSEEK-CONFIG
;;;;     is that validation and defaulting, called from ACTIVATE so a malformed
;;;;     row registers nothing.
;;;;
;;;;   The companion invariant plugin has no counterpart
;;;;     `src/invariant.ts' registers `@deepseek-ai/dsh-invariants' validation
;;;;     for restored, created, and appended watermarks.  This port does not
;;;;     port the invariants service, and the acceptance fold validates every
;;;;     watermark it reads on its own, so the companion would only add a second
;;;;     spelling of the same checks.  See the test suite.

(in-package #:eikonal.harness.native.session-log-deepseek)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +session-log-deepseek-name+ 'session-log-deepseek
  "The module's diagnostic name, for the row id and the plugin spec it replaced.")

(alexandria:define-constant +session-log-field-name+ "dsh_session_log"
  :test #'equalp
  :documentation "The top-level request field this provider owns, spelled as the wire key it is.

A string rather than a keyword: it is a JSON property name, and a keyword would
be written as its downcased name.  A DEFPARAMETER and not a DEFCONSTANT, because a
constant cannot hold a string without a redefinition warning.")

(defconstant +acceptance-event-type+ :session-log-deepseek/delivery-accepted
  "The canonical event type recording one accepted delivery.

The very symbol EIKONAL.HARNESS.CORE.SESSION lists in its known-event vocabulary, so the
event is a recognized log record rather than an opaque ignorable one.")

(defconstant +max-safe-integer+ 9007199254740991
  "2^53-1, the largest integer JavaScript represents exactly as a Number.

A local copy of the bound EIKONAL.HARNESS.CORE.SESSION keeps private.  A format generation
above it would arrive rounded at a JavaScript reader of the acceptance event.")

(alexandria:define-constant +session-log-deepseek-inject+ (list 'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions
        +sessions-service-name+)
  :test #'equalp
  :documentation "The services the original plugin declared, in its own order.

The native service takes the session store instance as a constructor argument;
this constant is the row's dependency spelling, which still names the registry
because API-EXTENSION-REGISTER reaches it through the registration context.  Both
names have to be the very symbols their services were provided under: a context
resolves a service by symbol identity, and two packages spelling
`deepseek-llm-api-extensions' intern two different symbols.  The key is the native
registry package's own symbol, so the adapter's `:provide' mapping and this list
must name it.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :enabled (schemastery:schema-default (schemastery:schema-boolean) t)))
  "The module's configuration shape: `enabled', defaulting to true.")

(defun validate-config (config)
  "Validate CONFIG against the module's schema.

Answers `(VALUES OUTPUT NIL)' or `(VALUES NIL ISSUES)', the shape a Cordis
configuration channel consumes; RESOLVE-SESSION-LOG-DEEPSEEK-CONFIG is the native
service's entry point."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-session-log-deepseek-config (config)
  "Validate CONFIG and answer the deployment policy, `enabled' defaulted to true.

The plugin channel's `:config' validator handed its output to ACTIVATE, so an
omitted `enabled' arrived as true there.  The native service has no configuration
channel, so the schema's default is applied here and a malformed row refuses
before the field is registered."
  (multiple-value-bind (value issues) (validate-config config)
    (when issues
      (error 'cordis:validation-error :issues issues))
    value))

;;; ---------------------------------------------------------------------------
;;; The acceptance fold
;;; ---------------------------------------------------------------------------

(defvar *acceptance-folds* (make-hash-table :test 'eq :weakness :key)
  "Per-session fold of the accepted sequence watermark.

Keyed by the session object, so a session the caller drops stops pinning its
fold; each value is `(:scanned-events N :through-seq M)', the first being how
much of the log has already been scanned and the second the greatest accepted
sequence found so far (-1 before any accepted request).")

(defun %safe-integer-p (value)
  "Whether VALUE is a non-negative integer a JavaScript reader represents exactly.

An integral float counts, as the original's `Number.isSafeInteger' has it: this
port's JSON reader keeps a literal like `5.0' a double."
  (and (or (integerp value)
           (and (floatp value) (= value (fround value))))
       (<= 0 value +max-safe-integer+)))

(defun %acceptance-format-version (event)
  "The format generation EVENT states, or 0 when it states none.

`sessionFormatVersion ?? 0' treats an absent member and JSON null alike, and JSON
null is the symbol NULL here rather than NIL."
  (let ((value (delivery-accepted-event-session-format-version event)))
    (if (or (null value) (json-null-p value)) 0 value)))

(defun %fold-acceptance (session event through-seq)
  "Validate one acceptance EVENT of SESSION and answer the updated watermark.

Signals MALFORMED-ACCEPTANCE-FORMAT-VERSION-ERROR for a generation that is not a
non-negative safe integer, and MALFORMED-ACCEPTANCE-WATERMARK-ERROR for a
watermark that does not name an earlier event of this session.  An event of
another format generation, or one naming another session, leaves THROUGH-SEQ
unchanged — it is inert, not malformed."
  (let ((data (event-data event))
        (seq (event-seq event)))
    (let ((format-version (%acceptance-format-version event)))
      (unless (%safe-integer-p format-version)
        (error (make-malformed-acceptance-format-version-error seq)))
      ;; An event of another generation is inert: its sequence was frozen under a
      ;; vocabulary this build does not interpret, so comparing it would be
      ;; meaningless rather than wrong.
      (if (/= format-version (session-header-version (session-header session)))
          through-seq
          (let ((accepted-seq
                  (handler-case (session-seq (getf data :through-seq))
                    (invalid-log-position-error ()
                      (error (make-malformed-acceptance-watermark-error seq))))))
            (let ((session-id (getf data :session-id)))
              (when (or (not (stringp session-id))
                        (zerop (length session-id))
                        (>= accepted-seq seq))
                (error (make-malformed-acceptance-watermark-error seq))))
            ;; A watermark naming another session is an inherited parent marker
            ;; inside a fork; it is inert for this session's own tail.
            (if (string/= (getf data :session-id) (session-id session))
                through-seq
                (max through-seq accepted-seq)))))))

(defun accepted-through (session)
  "The highest sequence SESSION has durably recorded as accepted.

Folds only acceptance events appended after the previous scan, so a call on an
unchanged session reads no event, and answers -1 before any accepted request.

Signals MISSING-EVENT-ERROR when a position below the captured length has no
event, MALFORMED-ACCEPTANCE-FORMAT-VERSION-ERROR for a malformed generation, and
MALFORMED-ACCEPTANCE-WATERMARK-ERROR for a malformed watermark."
  (let* ((previous (gethash session *acceptance-folds*))
         (through-seq (if previous (getf previous :through-seq) -1))
         (length (session-next-seq session))
         (start (if previous (getf previous :scanned-events) 0)))
    (loop for index from start below length
          for event = (session-at session index :decode nil)
          do (when (null event)
               (error (make-missing-event-error index length)))
             (when (eq (event-type event) +acceptance-event-type+)
               (setf through-seq (%fold-acceptance session event through-seq))))
    (setf (gethash session *acceptance-folds*)
          (list :scanned-events length :through-seq through-seq))
    through-seq))

;;; ---------------------------------------------------------------------------
;;; The wire translation
;;; ---------------------------------------------------------------------------

(defun %type-spelling (type)
  "TYPE spelled the way the wire JSON spells an event type.

A keyword's name is upper case, and the wire vocabulary is lower case with a
slash; a string type is already a spelling."
  (if (stringp type) type (string-downcase (symbol-name type))))

(defun %wire-surface-op (op)
  "OP translated from the surface vocabulary to the raw wire form.

`:APPEND' is the string `append'; a replacement operation is the raw-number
object with the two ends it shadows."
  (if (eq op :append)
      "append"
      (list "op" "replace"
            "startSeq" (surface-op-start-seq op)
            "endSeq" (surface-op-end-seq op))))

(defun %wire-header (session)
  "SESSION's logical header translated to the raw external request object.

Each optional member is present only when the header states it, and the seeded
marker is replaced by the exact inherited prefix length, which is what the wire
records instead of the boolean."
  (let* ((header (session-header session))
         (result (list "version" (session-header-version header)
                       "id" (session-header-id header)
                       "createdAt" (session-header-created-at header))))
    (flet ((add (key value)
             (setf result (append result (list key value)))))
      (when (session-header-cwd header)
        (add "cwd" (session-header-cwd header)))
      (when (session-header-parent-session header)
        (add "parentSession" (session-header-parent-session header)))
      (when (session-header-is-seeded-p header)
        (add "seedLength" (session-inherited-event-count session)))
      (when (session-header-origin header)
        (add "origin" (string-downcase (symbol-name (session-header-origin header)))))
      (when (session-header-delegation-depth header)
        (add "delegationDepth" (session-header-delegation-depth header)))
      (when (session-header-agent-preset header)
        (add "agentPreset" (session-header-agent-preset header))))
    result))

(defun %wire-event (event)
  "EVENT translated to the raw-number external wire object.

A surface event carries its placement and, except for an assistant message, the
earlier events it derives from.  A recognized log-only event carries nothing
more.  An unrecognized event is opaque: only an ignorable one may be restored,
and its metadata is passed through uninterpreted."
  (let* ((type (event-type event))
         (result (list "seq" (event-seq event)
                       "time" (event-time event)
                       "data" (event-data event))))
    (when (event-ignorable event)
      (setf result (append result (list "ignorable" t))))
    (setf result (append result (list "type" (%type-spelling type))))
    (cond
      ((member type '(:system/message :user/message :tool/result))
       (setf result (append result (list "surfaceOp" (%wire-surface-op (event-surface-op event)))))
       (let ((sources (event-source-event-seqs event)))
         (when sources
           (setf result (append result (list "sourceEventSeqs" sources)))))
       result)
      ((eq type :assistant/message)
       (append result (list "surfaceOp" (%wire-surface-op (event-surface-op event)))))
      ((and (not (known-session-event-type-p type))
            (eq (event-ignorable event) t))
       (when (member :surface-op event)
         (setf result (append result (list "surfaceOp" (getf event :surface-op)))))
       (when (member :source-event-seqs event)
         (setf result (append result (list "sourceEventSeqs" (getf event :source-event-seqs)))))
       result)
      (t result))))

;;; ---------------------------------------------------------------------------
;;; The contribution
;;; ---------------------------------------------------------------------------

(defun %prepare-session-log (store request)
  "Prepare the `dsh_session_log' contribution for REQUEST, or NIL.

An absent session id, or one naming no live session, contributes nothing: there is
no canonical log to send.  A session with no events yet contributes nothing
either, because there is no watermark to state."
  (let ((session-id (api-extension-request-session-id request)))
    (if (null session-id)
        nil
        (let ((session (session-store-get store session-id)))
          (if (null session)
              nil
              (let ((snapshot (session-events session 0 nil :decode nil)))
                (if (zerop (length snapshot))
                    nil
                    (let* ((after-seq (accepted-through session))
                           (through-seq (event-seq (aref snapshot (1- (length snapshot)))))
                           (suffix (session-events session (1+ after-seq) nil :decode nil))
                           (version (session-header-version (session-header session))))
                      (list
                       :value
                       (list "version" 1
                             "sessionFormatVersion" version
                             "session" (%wire-header session)
                             "afterSeq" after-seq
                             "throughSeq" through-seq
                             "events" (map 'vector #'%wire-event (coerce suffix 'list)))
                       :accept
                       (lambda ()
                         (session-append
                          session +acceptance-event-type+
                          (list :session-id (session-id session)
                                :session-format-version version
                                :through-seq through-seq))))))))))))

(defun apply-session-log-deepseek (ctx store config)
  "Register the `dsh_session_log' request contribution when CONFIG enables it.

CTX is the registration context and STORE the session store the prepared value
reads.  The field is registered as an effect of CTX's fiber, so disposing it
withdraws the contribution, and the answer is that effect's disposer — or NIL when
the configuration disables the contribution.  Configuration is `enabled', which
defaults to true; the original's `config.enabled !== true' refuses everything but
a stated true, so NIL and any other value leave the field unregistered."
  (let ((resolved (resolve-session-log-deepseek-config config)))
    (when (eq (getf resolved :enabled) t)
      (api-extension-register
       ctx +session-log-field-name+
       (lambda (request) (%prepare-session-log store request))))))

(define-service session-log-deepseek-service
    (:documentation
     "The incremental canonical session log as one official DeepSeek request field.

CONTEXT is the registration context the field's effect belongs to; STORE is the
session store the prepared value reads.  CONFIGURATION is the deployment policy,
`enabled' defaulting to true.  API-EXTENSION-REGISTER reaches the request-field
registry through CONTEXT, which is why the row still injects the registry.")
  ((context :initarg :context :reader session-log-deepseek-service-context)
   (store :initarg :store :reader session-log-deepseek-service-store)
   (configuration :initarg :configuration :initform nil
                  :reader session-log-deepseek-service-configuration)
   (disposers :initform '() :accessor session-log-deepseek-service-disposers)))

(defmethod activate ((service session-log-deepseek-service))
  "Register the contribution, resolving the configuration first.

The configuration is resolved before the registration, so a malformed `enabled'
refuses the service without contributing a field."
  (let ((disposer
          (apply-session-log-deepseek
           (session-log-deepseek-service-context service)
           (session-log-deepseek-service-store service)
           (session-log-deepseek-service-configuration service))))
    (setf (session-log-deepseek-service-disposers service)
          (if disposer (list disposer) '()))
    service))

(defmethod deactivate ((service session-log-deepseek-service))
  (dolist (dispose (reverse (session-log-deepseek-service-disposers service)))
    (funcall dispose))
  (setf (session-log-deepseek-service-disposers service) '())
  (values))

