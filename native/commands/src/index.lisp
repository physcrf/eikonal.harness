;;;; index.lisp --- the native human-command registry
;;;;
;;;; Port of @deepseek-ai/dsh-commands (src/index.ts), and of its Cordis service
;;;; shape into a native one.  A consumer registers slash commands on the
;;;; context-global layer or on one agent's scope, the registry lists the
;;;; effective descriptors after scoped shadowing, parses a submitted line, and
;;;; executes a resolved command without sending it to the model, logging the
;;;; command/run + command/done lifecycle pair around the handler.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The Typert Remote face is not ported
;;;;
;;;;     `CommandRuntime extends TypertRemoteService' and marks `list' and
;;;;     `execute' with `@Remote'.  This repository does not port typert's
;;;;     Remote (see EIKONAL.HARNESS.CORE.AGENT and EIKONAL.HARNESS.LLM.LLM, which record the same), so
;;;;     the service is a native service and the two members are plain local
;;;;     functions: COMMAND-RUNTIME-LIST and COMMAND-RUNTIME-EXECUTE.
;;;;     `register', `find', and `registerFileReceiptResolver' were never Remote
;;;;     and are ported as COMMAND-RUNTIME-REGISTER, COMMAND-RUNTIME-FIND, and
;;;;     COMMAND-RUNTIME-REGISTER-FILE-RECEIPT-RESOLVER.
;;;;
;;;;   The plugin tail is a native service
;;;;
;;;;     `cordis:defservice' with `:provide' becomes COMMAND-RUNTIME-SERVICE.
;;;;     The registration context, the optional attachment store, and the host's
;;;;     warning sink are constructor arguments, so no body resolves a service
;;;;     through `cordis:context-get'.  The layer store is built once the
;;;;     instance exists, because its change notification is bound to it.
;;;;     ACTIVATE keeps every disposer and DEACTIVATE runs them in reverse; this
;;;;     registry owns no registration of its own, so the list is empty today —
;;;;     the same contract every native service keeps for the effects it does
;;;;     own.  The `commands/change' notification still dispatches through the
;;;;     host's Cordis event bus, because that is where consumers register their
;;;;     observers.
;;;;
;;;;   The legacy operations keep working on this class
;;;;
;;;;     The legacy package's four generic slot accessors and the framework's
;;;;     SERVICE-CTX are specialized on this class at the end of this file, so a
;;;;     consumer that still imports the legacy functions can call them with the
;;;;     object the tree provides under +COMMANDS-SERVICE-NAME+ and see no
;;;;     difference.  Native consumers call the functions defined here; both
;;;;     spellings see the same state.  The bridge goes away with the legacy
;;;;     package.
;;;;
;;;;   `brand.ts' is two identity functions
;;;;
;;;;     `CommandDefinitionId()' and `CommandId()' are each `return value as T';
;;;;     a brand is a type-level device with no runtime counterpart, so
;;;;     COMMAND-DEFINITION-ID and COMMAND-ID return their argument and perform
;;;;     no validation.
;;;;
;;;;   `types.ts' has no runtime content
;;;;
;;;;     It declares the submit-attachment union, the input descriptor, the
;;;;     result union, the execution, the descriptor, and the source map.  A
;;;;     Common Lisp package has no type-only module, so the shapes live in the
;;;;     docstrings of the functions that carry them.
;;;;
;;;;   The wire shapes use string keys, the internal plists keyword keys
;;;;
;;;;     A `CommandDefinition' and a `CommandDescriptor' are plists keyed by the
;;;;     original's own field names — "definitionId", "name", "description",
;;;;     "input" (itself ("hint" … ["attachments" T])), and the runtime-only
;;;;     "recordInput" and "handler" — because a descriptor is handed to a UI
;;;;     protocol, the way DEFINE-TOOL keys its definition.  An absent optional
;;;;     member is omitted, and an array is a vector.  A handler's
;;;;     `CommandInvocation' and its `CommandResult' are Lisp-facing plists, so
;;;;     they use keyword kebab-case keys (`:raw-input', `:source-event-seq'),
;;;;     and the result's `kind' is a keyword from the closed vocabulary
;;;;     :SUCCESS / :ERROR.
;;;;
;;;;   Registration is a scope-layer effect
;;;;
;;;;     `ScopedLayers' and `NamedEntries' are ported in EIKONAL.HARNESS.CORE.SCOPE; the
;;;;     layer is the named-entry table itself, so SCOPED-LAYERS-MERGE already
;;;;     answers the insertion-ordered alist the registry's `view' walks, with
;;;;     the nearest scope shadowing an outer one.
;;;;
;;;;   A promise is its value, and admission and execution are synchronous
;;;;;
;;;;     The original awaits `admitEncodedImages' and races the handler's
;;;;     promise against the request signal in `withAbort'.  There is no event
;;;;     loop here: the handler contract is a synchronous `CommandResult' plist
;;;;     (as DEFINE-TOOL's `execute' is), and EXECUTE checks the signal once
;;;;     before the lifecycle opens and once after the handler returns — the
;;;;     same two points the original's `withAbort' checks, so an abort raised
;;;;     inside the handler still wins over its answer.  The parts of the
;;;;     original that exist only to stop awaiting an uncooperative promise
;;;;     (the abort listener, the settled-promise no-op, the wrapping of a
;;;;     rejected non-Error value) have no counterpart and are not ported.
;;;;
;;;;   A `commands/change' observer that returns a rejected promise has no arm
;;;;
;;;;     The original contains a synchronous throw and a returned rejected
;;;;     promise independently, warning `commands/change listener threw: ' and
;;;;     `commands/change listener rejected: ' respectively.  A Common Lisp
;;;;     listener returns a value with no rejection channel, so only the
;;;;     synchronous-throw arm remains; its warning renders the condition
;;;;     without the JavaScript `Error: ' class prefix the original's String
;;;;     coercion adds.
;;;;
;;;;   A rendered thrown value drops the JavaScript class prefix
;;;;
;;;;     `renderThrown' is `String(value)', which prefixes an `Error' with
;;;;     `Error: '.  PRINC-TO-STRING of a condition writes its report, so a
;;;;     lifecycle `command/done' error text is the same sentence without that
;;;;     prefix.

(in-package #:eikonal.harness.native.commands)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------
;;; +COMMANDS-SERVICE-NAME+ is imported from the legacy package: the row's
;;; `:provide' alist maps this service onto that exact symbol, so both sides
;;; must name one symbol.

(alexandria:define-constant +command-name-pattern+ "^[a-z][a-z0-9_-]*$"
  :test #'equalp
  :documentation "The command name vocabulary, the original's COMMAND_NAME without its `/u'.")

(alexandria:define-constant +command-line-pattern+ "^/([a-z][a-z0-9_-]*)(?=$|[\\t\\n\\r ])"
  :test #'equalp
  :documentation "The accepted slash-command boundary, the original's `exec' regular expression.

The name is the first capture group and the match's end is where the verbatim
raw input begins, so the lookahead admits a whole line or a separator that
`parseCommand' keeps.")

(alexandria:define-constant +empty-attachments+ (vector)
  :test #'equalp
  :documentation "The shared attachment answer for an attachment-free invocation.

A fresh empty vector stands in for the original's frozen NO_ATTACHMENTS: a
Common Lisp vector cannot be frozen, and no caller mutates the registry's
answer.")

;;; ---------------------------------------------------------------------------
;;; Small predicates
;;; ---------------------------------------------------------------------------

(defun %field (object name)
  "NAME's value in OBJECT, or NIL when absent.

A `CommandDefinition' and a `CommandDescriptor' are keyed by wire field names,
so their keys are strings and GETF cannot read them.  This reads through
JSON-OBJECT-FIELD, the reader EIKONAL.HARNESS.CORE.TOOLS uses for the same reason, which
matches with EQUAL."
  (json-object-field object name))

(defun %stated-p (object name)
  "Whether OBJECT states NAME, whether or not its value is NIL.

The original reads `KEY in object', which distinguishes an absent member from a
member whose value is `undefined' or `null'; a plist keyed by wire names needs the
same distinction, so this asks JSON-OBJECT-FIELD's second value."
  (nth-value 1 (json-object-field object name)))

(defun %blank-p (string)
  "Whether STRING is empty or only whitespace, the original's `trim().length === 0'."
  (zerop (length (string-trim '(#\Space #\Tab #\Newline #\Return #\Page)
                              string))))

(defun %command-name-valid-p (name)
  "Whether NAME is a syntactically valid command name, the original's `COMMAND_NAME.test'."
  (and (stringp name)
       (multiple-value-bind (start end) (cl-ppcre:scan +command-name-pattern+ name)
         (and start (zerop start) (eql end (length name))))))

(defun %render-thrown (value)
  "Render VALUE the way the original's `renderThrown' does, without its class prefix.

A condition is written through its report, which is what a Common Lisp surface
shows; anything else is printed, and a value that cannot be printed at all
answers the original's unrenderable fallback."
  (handler-case (princ-to-string value)
    (error () "<unrenderable thrown value>")))

(defun %result-kind-name (kind)
  "KIND spelled the way the original's `String(result.kind)' spells it."
  (cond ((null kind) "null")
        ((symbolp kind) (string-downcase (symbol-name kind)))
        ((stringp kind) kind)
        (t (princ-to-string kind))))

;;; ---------------------------------------------------------------------------
;;; The two identity constructors of `brand.ts'
;;; ---------------------------------------------------------------------------

(defun command-definition-id (id)
  "Brand ID as a CommandDefinitionId, answering it unchanged.

The original returns `id as CommandDefinitionId'; a brand is a type-level device
with no runtime counterpart, so this is the identity and performs no
validation.  ID is the stable identity the registering plugin chooses."
  id)

(defun command-id (id)
  "Brand ID as a CommandId, answering it unchanged.

The original returns `id as CommandId'; no validation is performed.  ID is the
executor-minted pairing id."
  id)

;;; ---------------------------------------------------------------------------
;;; The parser
;;; ---------------------------------------------------------------------------

(defun parse-command (line)
  "Parse an exact slash command without normalizing its trailing input.

LINE is a complete candidate command line.  Answers a plist of `:NAME' — the
lowercase command name without the leading slash — and `:RAW-INPUT', the exact
text following the name including separator whitespace; or NIL when the line is
not a command.

CL-PPCRE's scanner answers four values: the match bounds and two register vectors,
the first of which holds the name capture.  CL-PPCRE numbers registers from zero
over the parenthesized groups — the whole match is the first return value, not
register zero — so this pattern's single capture is element zero of REG-STARTS
and REG-ENDS."
  (multiple-value-bind (start end reg-starts reg-ends)
      (cl-ppcre:scan +command-line-pattern+ line)
    (when start
      (list :name (subseq line (aref reg-starts 0) (aref reg-ends 0))
            :raw-input (subseq line end)))))

;;; ---------------------------------------------------------------------------
;;; Validating a definition
;;; ---------------------------------------------------------------------------

(defun %definition-error (message)
  "Signal INVALID-COMMAND-DEFINITION-ERROR carrying MESSAGE."
  (error 'invalid-command-definition-error :message message))

(defun %normalize-input (name raw-input)
  "The normalized `input' descriptor for NAME, from RAW-INPUT.

Rejects a value that is not an object or that carries no string hint, and an
untrimmed-empty hint; returns the frozen-in-the-original descriptor, spelling
`attachments' only when the caller set it true."
  (unless (and (listp raw-input) (consp raw-input))
    (%definition-error (format nil "command \"~a\" input hint must be a string" name)))
  (let ((hint (%field raw-input "hint")))
    (unless (stringp hint)
      (%definition-error (format nil "command \"~a\" input hint must be a string" name)))
    (when (%blank-p hint)
      (%definition-error (format nil "command \"~a\" input hint must not be empty" name)))
    (when (and (%stated-p raw-input "attachments")
               (not (eq (%field raw-input "attachments") t))
               (not (null (%field raw-input "attachments"))))
      (%definition-error (format nil "command \"~a\" input attachments flag must be a boolean" name)))
    (if (eq (%field raw-input "attachments") t)
        (list "hint" hint "attachments" t)
        (list "hint" hint))))

(defun %normalize-definition (definition)
  "Validate and detach one untrusted command DEFINITION at the registry boundary.

Answers a plist of the normalized `definition' (which keeps `recordInput' and
`handler') and the handler-free `descriptor' a UI protocol reads.  Signals
INVALID-COMMAND-DEFINITION-ERROR on any metadata violation."
  (let ((name (%field definition "name"))
        (description (%field definition "description"))
        (handler (%field definition "handler")))
    (unless (%command-name-valid-p name)
      (%definition-error
       (format nil "command name \"~a\" must match /^[a-z][a-z0-9_-]*$/u" name)))
    (unless (stringp description)
      (%definition-error (format nil "command \"~a\" description must be a string" name)))
    (when (%blank-p description)
      (%definition-error (format nil "command \"~a\" description must not be empty" name)))
    (unless (functionp handler)
      (%definition-error (format nil "command \"~a\" handler must be a function" name)))
    (let* ((definition-id-p (%stated-p definition "definitionId"))
           (record-input-p (%stated-p definition "recordInput"))
           (input (when (%stated-p definition "input")
                    (%normalize-input name (%field definition "input"))))
           (head (append
                  (when definition-id-p
                    (list "definitionId" (%field definition "definitionId")))
                  (list "name" name "description" description))))
      (list "definition"
            (append head
                    (when input (list "input" input))
                    (when record-input-p
                      (list "recordInput" (%field definition "recordInput")))
                    (list "handler" handler))
            "descriptor"
            (append head
                    (when input (list "input" input)))))))

;;; ---------------------------------------------------------------------------
;;; Validating a handler result
;;; ---------------------------------------------------------------------------

(defun %result-error (message)
  "Signal INVALID-COMMAND-RESULT-ERROR carrying MESSAGE."
  (error 'invalid-command-result-error :message message))

(defun %normalize-result (command value)
  "Validate and detach an untrusted handler result for COMMAND.

VALUE is the handler's `CommandResult' plist.  Answers the normalized result,
carrying `:kind' and the members the caller supplied; signals
INVALID-COMMAND-RESULT-ERROR on a value that is not a well-formed result.

`sourceEventSeq' must be a non-negative safe integer when supplied.  The
original also rejects a `-0', which no Common Lisp integer distinguishes from
`0', so that check has no counterpart."
  (unless (and (listp value) (consp value))
    (%result-error (format nil "command \"~a\" handler must return a CommandResult" command)))
  (unless (%stated-p value :kind)
    (%result-error (format nil "command \"~a\" handler must return a CommandResult" command)))
  (let ((kind (getf value :kind)))
    (cond
      ((eq kind :success)
       (let ((text-p (%stated-p value :text))
             (seq-p (%stated-p value :source-event-seq)))
         (when (and text-p (not (stringp (getf value :text))))
           (%result-error
            (format nil "command \"~a\" success text must be a string when supplied" command)))
         (when seq-p
           (let ((seq (getf value :source-event-seq)))
             (unless (and (integerp seq) (>= seq 0) (<= seq (1- (expt 2 53))))
               (%result-error
                (format nil "command \"~a\" success sourceEventSeq must be a non-negative safe integer when supplied"
                        command)))))
         (append (list :kind :success)
                 (when text-p (list :text (getf value :text)))
                 (when seq-p (list :source-event-seq (getf value :source-event-seq))))))
      ((eq kind :error)
       (let ((text (getf value :text)))
         (unless (and (stringp text) (not (%blank-p text)))
           (%result-error
            (format nil "command \"~a\" error text must be a non-empty string" command)))
         (list :kind :error :text text)))
      (t
       (%result-error
        (format nil "command \"~a\" returned unknown result kind \"~a\""
                command (%result-kind-name kind)))))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service command-runtime-service
    (:documentation
     "Human-command registry, registered as the `commands' service.

A definition registered through a plain context is global; one registered through
a scope-owned child of an agent context shadows globals for that agent.
REGISTER takes the reading context, which is how that scope is chosen: there is
no Cordis traceable proxy here, so the context is explicit — the convention
EIKONAL.HARNESS.CORE.TOOLS's TOOL-RUNTIME-REGISTER already follows.

CONTEXT is the registration context the registry notifies `commands/change'
observers through.  ATTACHMENTS is the optional attachment store instance the
composition supplies; NIL means none is composed, which is a deployment the
executor answers with an error result.  WARN is the host's warning sink, taken as
a function so this class names no Cordis logger.")
  ((layers :initform nil :accessor command-runtime-service-layers)
   (command-seq :initform 0 :accessor command-runtime-service-command-seq)
   (instance-token :initform (subseq (random-uuid) 0 8)
                   :reader command-runtime-service-instance-token)
   (file-receipt-resolver :initform nil
                          :accessor command-runtime-service-file-receipt-resolver)
   (context :initarg :context :reader command-runtime-service-context)
   (attachments :initarg :attachments :initform nil
                :reader command-runtime-service-attachments)
   (warn :initarg :warn :reader command-runtime-service-warn)
   (disposers :initform '() :accessor command-runtime-service-disposers)))

(defmethod initialize-instance :after ((runtime command-runtime-service)
                                       &key &allow-other-keys)
  "Build the layer store, which needs the constructed service to notify through."
  (setf (command-runtime-service-layers runtime)
        (make-scoped-layers
         (lambda (scope-key) (%make-command-layer scope-key))
         (lambda () (%notify-change runtime)))))

(defmethod activate ((runtime command-runtime-service))
  "Start the registry.

The registry owns no registration of its own: consumers register commands and a
file-receipt resolver through it, and each registration's disposer belongs to the
registering context.  The slot is therefore set to the empty list here, which is
the same contract every native service keeps for the effects it does own."
  (setf (command-runtime-service-disposers runtime) '())
  runtime)

(defmethod deactivate ((runtime command-runtime-service))
  "Run every disposer this registry owns, in reverse registration order.

Safe after a partial ACTIVATE: an empty list is the normal state, so this is a
no-op for the effects consumers own."
  (dolist (dispose (reverse (command-runtime-service-disposers runtime)))
    (funcall dispose))
  (setf (command-runtime-service-disposers runtime) '())
  (values))

(defun %make-command-layer (scope-key)
  "A command layer owned by SCOPE-KEY, or the context-global one when it is NIL.

The duplicate diagnostic differs by ownership: a global collision points the
caller at the per-agent plugin seam, a scoped one names its own scope."
  (make-named-entries
   (lambda (name)
     (make-condition 'command-already-registered-error
                     :name name
                     :scoped (not (null scope-key))))))

(defun %warn (runtime control &rest arguments)
  "Report CONTROL through RUNTIME's injected warning sink."
  (apply (command-runtime-service-warn runtime) control arguments))

(defun %notify-change (runtime)
  "Notify every `commands/change' observer, containing each failure on its own.

Cordis' own emit lets one synchronous throw starve the listeners registered after
it, and a registry notification is non-vetoing, so each callback is contained
independently.  The original's rejected-promise arm has no counterpart: a Common
Lisp listener returns a value with no rejection channel.

The event bus stays the host's: observers register through Cordis, so the
dispatch reads the constructor's registration context rather than a service
lookup."
  (let* ((ctx (command-runtime-service-context runtime))
         (callbacks (cordis:events-dispatch
                     (cordis:context-events ctx) :emit 'commands/change '() ctx)))
    (dolist (callback callbacks)
      (handler-case (funcall callback)
        (error (condition)
          (%warn runtime "commands/change listener threw: ~a"
                 (%render-thrown condition)))))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun command-runtime-register (runtime ctx definition)
  "Register a global or CTX-scoped command DEFINITION.

CTX decides the layer: a definition registered through a plain context is
context-global, while one registered through a scope-owned child of an agent
context is owned by that agent's scope and shadows the global entry of the same
name.  DEFINITION is a plist keyed by the original's own field names — `name',
`description', optional `definitionId', `input' (itself (`hint' …
[`attachments' T])), and optional `recordInput', `handler'.

Answers the exact effect disposer that unregisters this definition."
  (let* ((registered (%normalize-definition definition))
         (name (%field (%field registered "definition") "name")))
    (scoped-layers-effect
     (command-runtime-service-layers runtime)
     ctx
     (lambda (layer) (named-entries-insert layer name registered))
     :label "commands.register()")))

(defun command-runtime-register-file-receipt-resolver (runtime resolver)
  "Register the sole authority that resolves staged file receipts for commands.

RESOLVER is called with the receiving agent and a receipt id and answers a file
reference or NIL.  Registration is single-owner: a second registration refuses,
and answers the exact disposer that removes this resolver."
  (when (command-runtime-service-file-receipt-resolver runtime)
    (error 'command-receipt-resolver-error))
  (setf (command-runtime-service-file-receipt-resolver runtime) resolver)
  (lambda ()
    (when (eq (command-runtime-service-file-receipt-resolver runtime) resolver)
      (setf (command-runtime-service-file-receipt-resolver runtime) nil))
    nil))

;;; ---------------------------------------------------------------------------
;;; The effective view
;;; ---------------------------------------------------------------------------

(defun %command-view (runtime agent)
  "The effective command registrations for AGENT.

Global registrations followed by AGENT's own scope chain, nearest scope winning a
name, as an insertion-ordered alist keyed by command name."
  (scoped-layers-merge (command-runtime-service-layers runtime) agent #'identity))

(defun command-runtime-list (runtime agent)
  "List the effective immutable command descriptors for AGENT.

AGENT is the exact receiving agent and the scoped-layer key.  Answers a vector of
handler-free descriptors after scoped shadowing, sorted by name."
  (let ((descriptors (loop for cell in (%command-view runtime agent)
                           collect (%field (cdr cell) "descriptor"))))
    (coerce (sort descriptors #'string<
                  :key (lambda (descriptor) (%field descriptor "name")))
            'vector)))

(defun command-runtime-find (runtime agent name)
  "Resolve one effective command definition for AGENT, by NAME without a slash.

Answers the scoped shadow or the global definition, or NIL."
  (let ((cell (assoc name (%command-view runtime agent) :test #'equal)))
    (and cell (%field (cdr cell) "definition"))))

;;; ---------------------------------------------------------------------------
;;; The lifecycle pair
;;; ---------------------------------------------------------------------------

(defun %mint-command-id (runtime)
  "Mint the next pairing id.

Monotonic per runtime and instance-token-prefixed, so a resumed log never repeats
one."
  (incf (command-runtime-service-command-seq runtime))
  (format nil "cmd-~a-~a" (command-runtime-service-instance-token runtime)
          (command-runtime-service-command-seq runtime)))

(defun %append-lifecycle (session type data)
  "Append one log-only lifecycle event directly.

No turn is opened for it and no flush is forced: persistence observes the eager
`session/event' path and drains at ordinary checkpoints, like every other
standalone plugin event."
  (session-append session type data))

(defun %settle-thrown (runtime session command command-id error)
  "Contain a `command/done' error append for a thrown handler or admission failure.

The append failure is only warned about, so the handler's own error stays the
reported failure."
  (handler-case
      (%append-lifecycle session :command/done
                         (list :command-id command-id :kind :error
                               :text (%render-thrown error)))
    (error (append-error)
      (%warn runtime "command \"~a\": command/done append failed: ~a"
             command (%render-thrown append-error)))))

(defun %abort-error (signal)
  "SIGNAL's abort as one stable condition, the original's `abortError'.

A condition reason is answered as it stands so its identity survives; a string
reason becomes the abort's text; anything else takes the fixed default."
  (let ((reason (abort-signal-reason signal)))
    (cond ((typep reason 'condition) reason)
          ((stringp reason) (make-condition 'command-aborted-error :reason reason))
          (t (make-condition 'command-aborted-error :reason "command aborted")))))

(defun %cancellation-of (signal)
  "The normalized abort condition for SIGNAL when it has already aborted, else NIL."
  (when (and signal (abort-signal-aborted-p signal))
    (%abort-error signal)))

;;; ---------------------------------------------------------------------------
;;; Attachment admission
;;; ---------------------------------------------------------------------------
;;; The attachment store arrived as a constructor argument, so the executor
;;; never resolves it from a context.  A deployment that composes no store
;;; passes NIL, which the executor answers with an error result.

(defun %admit-command-attachments (store attachments resolve-file-receipt)
  "Admit a mixed command batch and restore its original image/file order.

ATTACHMENTS is a vector of `CommandSubmitAttachment' plists in submission order:
`(:type :image :media-type M :data D [:name N])' or `(:type :file :receipt-id R)'.
File receipts are resolved first, then the image batch is admitted in one call,
and the answers are recombined in the submitted order.  Signals an
ATTACHMENT-ERROR on an unknown receipt or a refused batch."
  (let ((files '()))
    (loop for attachment across attachments
          do (when (and (eq (getf attachment :type) :file)
                        (not (assoc (getf attachment :receipt-id) files :test #'equal)))
               (let ((file (funcall resolve-file-receipt (getf attachment :receipt-id))))
                 (unless file
                   (error 'attachment-error
                          :message "File upload receipt is unknown for this session."
                          :code :attachment-not-found))
                 (setf files (append files
                                     (list (cons (getf attachment :receipt-id) file)))))))
    (let* ((images (coerce
                    (loop for attachment across attachments
                          when (eq (getf attachment :type) :image)
                            collect (append
                                     (list :media-type (getf attachment :media-type)
                                           :data (getf attachment :data))
                                     (when (%stated-p attachment :name)
                                       (list :name (getf attachment :name)))))
                    'vector))
           (refs (if (zerop (length images))
                     (vector)
                     (admit-encoded-images store images)))
           (image-index 0)
           (blocks '()))
      (loop for attachment across attachments
            do (if (eq (getf attachment :type) :image)
                   (prog1 (push (list :type :image :attachment (aref refs image-index))
                                blocks)
                     (incf image-index))
                   (push (list :type :file
                               :attachment (cdr (assoc (getf attachment :receipt-id)
                                                       files :test #'equal)))
                         blocks)))
      (coerce (nreverse blocks) 'vector))))

;;; ---------------------------------------------------------------------------
;;; Execution
;;; ---------------------------------------------------------------------------

(defun command-runtime-execute (runtime agent line submitted-attachments signal)
  "Parse and execute a known command without sending it to the model.

A resolved command's lifecycle is logged: `command/run' is appended before the
handler runs, and `command/done' after settlement — a thrown or aborted handler
settles as `:KIND :ERROR'.  Both are direct log-only appends.  Admission misses
(syntax or unknown name) log nothing, because they never entered a handler.

Attachment admission is enforced here, not in the composer: attachments sent to a
command that does not declare `input.attachments', an absent attachment store, and
an exceeded image limit each settle as an error result before the handler runs.

AGENT is the exact receiving agent, LINE the complete slash-command line,
SUBMITTED-ATTACHMENTS a vector of submission-order attachment plists, and SIGNAL
the dispatching UI request's abort signal.  Answers
`(:COMMAND-ID id :RESULT result)', or NIL when the syntax or the name does not
resolve."
  (let ((parsed (parse-command line)))
    (when parsed
      (let* ((name (getf parsed :name))
             (raw-input (getf parsed :raw-input))
             (cell (assoc name (%command-view runtime agent) :test #'equal)))
        (when cell
          (let* ((definition (%field (cdr cell) "definition"))
                 (session (agent-session agent))
                 (omit-args (and (%stated-p definition "recordInput")
                                 (null (%field definition "recordInput")))))
            (let ((cancel (%cancellation-of signal)))
              (when cancel (error cancel)))
            (let ((command-id (%mint-command-id runtime)))
              (%append-lifecycle
               session :command/run
               (append (list :command-id command-id :name name)
                       (unless omit-args (list :args raw-input))
                       (list :source (list :kind :user))))
              (labels ((settle (result)
                         (%append-lifecycle
                          session :command/done
                          (append
                           (list :command-id command-id :kind (getf result :kind))
                           (when (%stated-p result :text)
                             (list :text (getf result :text)))
                           (when (and (eq (getf result :kind) :success)
                                      (%stated-p result :source-event-seq))
                             (list :source-event-seq
                                   (getf result :source-event-seq)))))
                         (list :command-id command-id :result result)))
                (let ((attachments +empty-attachments+)
                      (store (let ((slot (command-runtime-service-attachments runtime)))
                               ;; A composition may hand over a thunk so the store is
                               ;; resolved per execution, as the source's context
                               ;; lookup was; an instance is used as it stands.
                               (if (functionp slot) (funcall slot) slot))))
                  (when (plusp (length submitted-attachments))
                    (cond
                      ((not (eq t (%field (%field definition "input") "attachments")))
                       (return-from command-runtime-execute
                         (settle (list :kind :error
                                       :text (format nil "/~a does not accept attachments"
                                                     name)))))
                      ((null store)
                       (return-from command-runtime-execute
                         (settle
                          (list :kind :error
                                :text (format nil
                                              "/~a: attachments are unavailable because no attachment store is composed"
                                              name)))))
                      (t
                       (handler-case
                           (setf attachments
                                 (%admit-command-attachments
                                  store
                                  submitted-attachments
                                  (let ((resolver
                                         (command-runtime-service-file-receipt-resolver runtime)))
                                    (lambda (receipt-id)
                                      (when resolver
                                        (funcall resolver agent receipt-id))))))
                         (attachment-error (condition)
                           (return-from command-runtime-execute
                             (settle (list :kind :error
                                           :text (attachment-error-message condition)))))
                         (error (condition)
                           ;; A cancellation during admission is honored BEFORE the
                           ;; handler runs: a handler entered after the caller
                           ;; cancelled would duplicate the caller's retry.
                           (%settle-thrown runtime session name command-id condition)
                           (error condition)))
                       (let ((cancel (%cancellation-of signal)))
                         (when cancel
                           (%settle-thrown runtime session name command-id cancel)
                           (error cancel))))))
                  (let ((invocation (list :command-id command-id :agent agent
                                          :raw-input raw-input
                                          :attachments attachments
                                          :signal signal))
                        (result nil))
                    (handler-case
                        (let ((output (funcall (%field definition "handler") invocation)))
                          ;; The second abort check the original's `withAbort' makes
                          ;; after the handler: an abort raised inside the handler
                          ;; wins over its answer.  The rethrow is caught below, so
                          ;; the pair's `command/done' error is appended exactly once.
                          (let ((cancel (%cancellation-of signal)))
                            (when cancel (error cancel)))
                          (setf result (%normalize-result name output)))
                      (error (condition)
                        (%settle-thrown runtime session name command-id condition)
                        (error condition)))
                    (settle result)))))))))))

;;; ---------------------------------------------------------------------------
;;; Legacy protocol bridge
;;; ---------------------------------------------------------------------------
;;; The legacy package's `register', `find', `list', and `execute' are plain
;;; functions over these four generic slot accessors, and its notifier reads the
;;; framework's SERVICE-CTX.  Specializing all five on this class makes the
;;; legacy operations work on the object the tree provides under the shared
;;; service name, so consumers keep working unchanged while the row is swapped.
;;; Native consumers call the functions above instead; both spellings see the
;;; same state.

(defmethod eikonal.harness.interaction.commands::command-runtime-layers
    ((service command-runtime-service))
  (command-runtime-service-layers service))

(defmethod eikonal.harness.interaction.commands::command-runtime-command-seq
    ((service command-runtime-service))
  (command-runtime-service-command-seq service))

(defmethod eikonal.harness.interaction.commands::command-runtime-instance-token
    ((service command-runtime-service))
  (command-runtime-service-instance-token service))

(defmethod eikonal.harness.interaction.commands::command-runtime-file-receipt-resolver
    ((service command-runtime-service))
  (command-runtime-service-file-receipt-resolver service))

;; The legacy operations mutate two of the four slots (they mint the next
;; command id and install/withdraw the file-receipt resolver), and its layer
;; builder assigns the layer store from its own INITIALIZE-INSTANCE method.  A
;; reader method alone would leave those calls with no applicable SETF method,
;; so the accessors are bridged in both directions.

(defmethod (setf eikonal.harness.interaction.commands::command-runtime-layers)
    (value (service command-runtime-service))
  (setf (command-runtime-service-layers service) value))

(defmethod (setf eikonal.harness.interaction.commands::command-runtime-command-seq)
    (value (service command-runtime-service))
  (setf (command-runtime-service-command-seq service) value))

(defmethod (setf eikonal.harness.interaction.commands::command-runtime-file-receipt-resolver)
    (value (service command-runtime-service))
  (setf (command-runtime-service-file-receipt-resolver service) value))

(defmethod cordis:service-ctx ((service command-runtime-service))
  "The registration context, so a legacy notifier logs through it.

This class is not a framework service, so the accessor answers the constructor
argument instead of a framework slot."
  (command-runtime-service-context service))
