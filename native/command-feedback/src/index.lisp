;;;; index.lisp --- session feedback: the log-only event and its two producers
;;;;
;;;; Port of `packages/feedback/command-feedback/src/index.ts'.  A human remark
;;;; about a session is recorded as one authoritative `feedback/record' event.
;;;; Two surfaces produce it: the human-facing `/feedback' command, and the
;;;; `sessionFeedback' Host Remote a product surface records through.  Recording
;;;; appends one log-only event and starts no model work; the append is eager but
;;;; unflushed, so acknowledgement reports that the entry is logged, not that it
;;;; reached disk.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The Typert Remote face is not ported
;;;;
;;;;     `SessionFeedbackService extends TypertRemoteService' and marks `record'
;;;;     with `@Remote'.  This repository does not port typert's Remote (see
;;;;     EIKONAL.HARNESS.NATIVE.COMMANDS and EIKONAL.HARNESS.GOAL.GOAL, which record the same), so
;;;;     the class is an ordinary native service and `record' is the plain
;;;;     function SESSION-FEEDBACK-RECORD.  The published namespace and the
;;;;     Remote method name have no counterpart.
;;;;
;;;;   The plugin tail is two native services
;;;;
;;;;     upstream's `defplugin-class command-feedback' with `:inject' and a
;;;;     fiber-scoped ACTIVATE becomes COMMAND-FEEDBACK-SERVICE, a plain native
;;;;     service whose command registry and registration context are constructor
;;;;     arguments.  The `sessionFeedback' sub-plugin its ACTIVATE mounted becomes
;;;;     SESSION-FEEDBACK-SERVICE, whose live session store is a constructor
;;;;     argument.  Both are composed by the row's `native-context-plugin', so
;;;;     ACTIVATE keeps every disposer and DEACTIVATE runs them in reverse, and
;;;;     no body resolves a service through a context lookup.
;;;;
;;;;   A promise is its value, so every path is synchronous
;;;;
;;;;     `record' answers `Promise.resolve(...)' and the command handler answers a
;;;;     plain `CommandResult'.  There is no event loop here, so
;;;;     SESSION-FEEDBACK-RECORD answers its result plist directly and the handler
;;;;     is synchronous, as every handler in this port is.
;;;;
;;;;   The empty payload is +EMPTY-OBJECT+, not a plist
;;;;
;;;;     `recordFeedback' spreads two optional members, so a submission carrying
;;;;     neither records `{}'.  The empty plist is NIL here and NIL is JSON false,
;;;;     so the correctly spelled empty object is EIKONAL.HARNESS.UTIL.JSON's +EMPTY-OBJECT+,
;;;;     which is what an entry with neither member records.
;;;;
;;;;   The anonymous identity is read from the process home
;;;;
;;;;     `getOrCreateAnonymousUserId()' takes no arguments and resolves the
;;;;     harness home from the environment.  The port calls
;;;;     GET-OR-CREATE-ANONYMOUS-USER-ID the same way, so the acknowledgement
;;;;     reports whatever home the process is running under.  The original's tests
;;;;     mock the module to pin the id; a test here pins `$DSH_HOME' instead.
;;;;
;;;;   `snapshotEvents' is SESSION-EVENTS
;;;;
;;;;     A test reads the log through SESSION-EVENTS, and EVENT-DATA reads one
;;;;     event's payload.  The original's `deriveEventMessage' and `foldSurface'
;;;;     reads have the same answer through DERIVE-EVENT-MESSAGE, which is NIL for
;;;;     a `feedback/record' event.

(in-package #:eikonal.harness.native.command-feedback)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +command-feedback-name+ 'command-feedback
  "The plugin's name, as the symbol it is defined with.

Upstream exports `name = \'command-feedback''; a service here is named by its
native key, and this constant keeps the original's own spelling.")

(defparameter +command-feedback-inject+ (list +commands-service-name+)
  "The one service the original plugin's activation waited for: the command
registry it registers the `/feedback' command into.

A DEFPARAMETER rather than a constant because the value is a list, and SBCL
compares a constant's new value with the old one by EQL when it reloads a fasl.
The native service takes the registry as its RUNTIME constructor argument.")

(alexandria:define-constant +session-feedback-service-name+ 'session-feedback
  :test #'eq
  :documentation "The context key the Host Remote is provided under for its consumers.

A symbol, not the native service's keyword: a product surface resolves the service
by the symbol it imports, so the provider and the consumer must share the exact
symbol.  The row maps the native service name :SESSION-FEEDBACK-SERVICE to this
key.")

(alexandria:define-constant +feedback-usage+ "Usage: /feedback <text>"
  :test #'equalp
  :documentation "The one-line usage appended to a rejected submission.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal string on
reload without the EQL mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +feedback-categories+ '(:task-result :instruction-following :product-interaction
    :service-stability :resource-cost :security-privacy-permission :other)
  :test #'equalp
  :documentation "Every feedback category, in the order product surfaces present them.

Each surface owns its localized labels; the ids are durable log vocabulary, so
they are keywords here, as every closed vocabulary in this port is, and each
serializes to the string the original spells.  An ordered list stands in for the
original's frozen `as const' tuple.")

;;; ---------------------------------------------------------------------------
;;; The command-independent producer
;;; ---------------------------------------------------------------------------

(defun %trim (string)
  "STRING without surrounding whitespace, the original's `String.prototype.trim'.

The trimmed set is the standard's own for the whitespace a submission line can
carry: space, tab, newline, carriage return, and form feed."
  (string-trim '(#\Space #\Tab #\Newline #\Return #\Page) string))

(defun record-feedback (session entry)
  "Record one human remark ENTRY on SESSION as an authoritative log-only event.

ENTRY is a plist whose `:TEXT' — a free-text remark — and `:CATEGORY' — one
member of +FEEDBACK-CATEGORIES+ — are both optional, so a submission carrying
neither still records that the human asked for the session to be reviewed, which
is what authorizes log delivery.  Surrounding text whitespace is discarded and a
blank text is recorded as absent, so a recorded `:TEXT' is never empty; a
separate key given later never replaces an earlier entry, because every call
appends.

The event never enters model context or derived history: no surface operation is
declared and no message is derived from `feedback/record'."
  (let* ((raw-text (getf entry :text))
         (text (if (stringp raw-text) (%trim raw-text) ""))
         (category (getf entry :category))
         (data '()))
    (unless (zerop (length text))
      (setf data (append data (list :text text))))
    (when category
      (setf data (append data (list :category category))))
    (session-append session :feedback/record
                    (if data data +empty-object+))))

;;; ---------------------------------------------------------------------------
;;; The human command
;;; ---------------------------------------------------------------------------

(defun execute-feedback-command (invocation)
  "Validate, record, and acknowledge one `/feedback' submission.

INVOCATION is the command registry's own invocation plist, whose `:RAW-INPUT'
and `:AGENT' this reads.  Answers a `CommandResult' plist: a `:SUCCESS' naming
the receiving session and the anonymous user id, or an `:ERROR' when the raw
input holds no feedback text.

A rejected submission records nothing, so a return here leaves no
`feedback/record' event, and the anonymous id is never minted for it.  The
verbatim input is what is recorded: RECORD-FEEDBACK discards surrounding
whitespace, and nothing here parses command-like content."
  (let ((raw (getf invocation :raw-input)))
    (if (zerop (length (%trim raw)))
        (list :kind :error
              :text (format nil "Feedback text is required. ~a" +feedback-usage+))
        (let ((session (agent-session (getf invocation :agent))))
          (record-feedback session (list :text raw))
          (list :kind :success
                :text (format nil "Feedback recorded for session ~a~%Anonymous user: ~a."
                              (session-id session)
                              (get-or-create-anonymous-user-id)))))))

;;; ---------------------------------------------------------------------------
;;; The Host Remote
;;; ---------------------------------------------------------------------------

(define-service session-feedback-service
    (:documentation
     "The Host Remote a product surface records a session-level remark through.

STORE is the live session store a request's `:SESSION-ID' resolves through; it is
a constructor argument because a request names a session by id and there is
nothing to append to without the store.  Upstream's `record' is a `@Remote'
operation over typert's protocol; this port publishes no wire namespace, so the
entry point is SESSION-FEEDBACK-RECORD.")
  ((store :initarg :store :reader session-feedback-service-store)))

(defun session-feedback-record (service request)
  "Record one session-level remark through SERVICE.

REQUEST is a plist holding the target `:SESSION-ID' plus the optional `:TEXT' and
`:CATEGORY' that RECORD-FEEDBACK takes.  Answers the recorded postcondition
`(:OK T :VALUE (:RECORDED T))', or `(:OK NIL :ERROR (:CODE :SESSION-NOT-FOUND
:SESSION-ID ID))' when no live session carries the id — and then nothing is
recorded."
  (let* ((id (getf request :session-id))
         (store (session-feedback-service-store service))
         (session (session-store-get store id)))
    (if (null session)
        (list :ok nil
              :error (list :code :session-not-found :session-id id))
        (progn
          (record-feedback session request)
          (list :ok t :value (list :recorded t))))))

;;; ---------------------------------------------------------------------------
;;; The command service
;;; ---------------------------------------------------------------------------

(defun register-command-feedback (ctx runtime)
  "Register the global `/feedback' command for every composed command adapter.

CTX is the registering context, which decides the command's layer and owns the
registration: disposing that fiber unregisters the command.  RUNTIME is the
command registry the definition registers into, injected by the service's
constructor rather than resolved through CTX.  The definition takes input — a
submission is a remark — and declares `recordInput' false, so the `command/run'
lifecycle event omits its `args' and the remark reaches the log only through the
authoritative `feedback/record' payload."
  (command-runtime-register
   runtime
   ctx
   (list "definitionId" (command-definition-id "@deepseek-ai/dsh-command-feedback")
         "name" "feedback"
         "description" "Record feedback about this session"
         "input" (list "hint" "<text>")
         "recordInput" nil
         "handler" #'execute-feedback-command)))

(define-service command-feedback-service
    (:documentation
     "The human-facing `/feedback' command as a native service.

CONTEXT is the registration context, which decides the command's layer and owns
the registration; RUNTIME is the command registry the definition registers into.
The `sessionFeedback' Host Remote is the sibling SESSION-FEEDBACK-SERVICE the
same row composes, exactly as the original plugin mounted it through
`ctx.plugin(SessionFeedbackService)'.")
  ((context :initarg :context :reader command-feedback-service-context)
   (runtime :initarg :runtime :reader command-feedback-service-runtime)
   (disposers :initform '() :accessor command-feedback-service-disposers)))

(defmethod activate ((service command-feedback-service))
  "Register the `/feedback' command and keep the registration's disposer."
  (setf (command-feedback-service-disposers service)
        (list (register-command-feedback (command-feedback-service-context service)
                                         (command-feedback-service-runtime service))))
  service)

(defmethod deactivate ((service command-feedback-service))
  "Run every registration disposer in reverse and forget the stack."
  (dolist (dispose (reverse (command-feedback-service-disposers service)))
    (funcall dispose))
  (setf (command-feedback-service-disposers service) '())
  (values))

