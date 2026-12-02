;;;; error.lisp --- the harness error base and the provider-message classifiers
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/error.ts).
;;;;
;;;; A harness error carries a stable machine-routable code beside its
;;;; human-readable message, and a cause chain a diagnostic surface can render.
;;;; The classifiers read provider wording, because a provider's error code is
;;;; its own taxonomy and the only portable signal is the text it sends.
;;;;
;;;; Four differences from the original:
;;;;
;;;;   A condition, not an Error subclass
;;;;     `HarnessError extends Error` becomes a CONDITION of type ERROR with a
;;;;     CODE slot and a CAUSE slot.  The original's `name` is the subclass
;;;;     constructor name, which CL spells `(class-name (class-of c))`, so
;;;;     ERROR-CHAIN reads that rather than a stored string.
;;;;
;;;;   The regexes are CL-PPCRE scanners
;;;;     `\s` in CL-PPCRE is ASCII whitespace, where JavaScript's also admits
;;;;     U+00A0 and the Unicode space separators.  A provider message that
;;;;     separates two words of a phrase with a non-breaking space is therefore
;;;;     not recognized here.  Every phrase these scanners look for is provider
;;;;     wire text, which is ASCII.
;;;;
;;;;   AggregateError members are not rendered
;;;;     `errorChain` brackets the members of an AggregateError, which exists to
;;;;     carry several failures out of one `Promise.any`.  There is no such
;;;;     construct here, so nothing carries a member list to render.
;;;;
;;;;   Hostile accessors collapse one node, not the chain
;;;;     The original's inner frames catch their own throws so that a throwing
;;;;     `toString` on one node leaves its ancestors intact.  Here the only way
;;;;     a render can throw is a PRINT-OBJECT method, and the same nesting holds:
;;;;     each level renders its cause inside its own guard.

(in-package #:eikonal.harness.native.llm)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

;;; HARNESS.ERROR is this package's own now that EIKONAL.HARNESS.LLM.LLM is
;;; retired: it is the one base every refusal family in the checkout extends,
;;; and the classifiers and the registry below are built on it.

(define-condition harness.error (error)
  ((code :initarg :code :reader harness.error.code)
   (cause :initarg :cause :initform nil :reader harness.error.cause)
   (message :initarg :message :reader harness.error.message))
  (:documentation
   "Base condition for harness failures, carrying a stable machine-routable code.

CODE is programmatic — NO_ADAPTER, INVALID_ARGS, INVARIANT — and distinct from
the human-readable MESSAGE.  Route on CODE, never by parsing MESSAGE.  CAUSE
holds the condition or value this one was raised over, or NIL.")
  (:report (lambda (condition stream)
             (write-string (harness.error.message condition) stream))))

(defun is-harness-error (value)
  "Whether VALUE is a HARNESS.ERROR.

The original narrows an arbitrary caught value for `instanceof` at a runtime
boundary; here the same test is TYPEP, and it is equally exact — a foreign
condition that happens to carry a code slot is not one."
  (typep value 'harness.error))

;;; ---------------------------------------------------------------------------
;;; The definition macro
;;; ---------------------------------------------------------------------------

(defstruct (harness-error-registration
            (:constructor make-harness-error-registration
                (name code abstract dynamic)))
  "One DEFINE-HARNESS-ERROR definition, as a value rather than a plist."
  (name nil)
  (code nil)
  (abstract nil :type boolean)
  (dynamic nil :type boolean))

(defparameter *harness-error-registry* nil
  "Every class DEFINED with DEFINE-HARNESS-ERROR, newest first.

The registry is a load-time conformance surface, not a dispatch table: it lets a
test assert that the code vocabulary stays SCREAMING_SNAKE, unique, and present
on every concrete class, including classes whose definition lives in another
system.")

(defun register-harness-error (name code abstract dynamic)
  "Record NAME's CODE, ABSTRACT flag, and DYNAMIC flag.

A dynamic class supplies its code at construction, so CODE is NIL in the registry
and DYNAMIC is true; the static audit still requires the throw sites to pass one."
  (let ((entry (find name *harness-error-registry*
                     :key #'harness-error-registration-name)))
    (if entry
        (setf (harness-error-registration-code entry) code
              (harness-error-registration-abstract entry) abstract
              (harness-error-registration-dynamic entry) dynamic)
        (push (make-harness-error-registration name code abstract dynamic)
              *harness-error-registry*)))
  name)

(defun harness-error-registrations ()
  "A snapshot of the registry, newest first."
  (copy-list *harness-error-registry*))

(defun report-harness-error (condition stream)
  "Report CONDITION with its MESSAGE, falling back to its CODE, then a noun.

The fallback is what a class with neither a default message nor a throw-site
message prints; a concrete class always carries one of the first two."
  (write-string (or (harness.error.message condition)
                    (harness.error.code condition)
                    "harness error")
                stream))

(defmacro define-harness-error (name (superclass)
                                (&key code message abstract no-outcome
                                      dynamic-code documentation report)
                                &body slots)
  "Define NAME as a condition under SUPERCLASS with a non-forgettable CODE.

SUPERCLASS is normally HARNESS.ERROR, or a family base defined with this macro.
Every concrete class must supply CODE, or declare itself with :ABSTRACT T (a
family base subclasses never construct), :NO-OUTCOME T (a failure deliberately
outside the outcome protocol), or :DYNAMIC-CODE T (the class takes its code at
construction, because the same class covers a closed or open code set).  Forgetting
all four is a macroexpansion error, so a new refusal cannot silently lose its
routable tag the way a bare DEFINE-CONDITION lets it.

CODE and MESSAGE become :DEFAULT-INITARGS.  SLOTS are passed to DEFINE-CONDITION
unchanged.  REPORT defaults to REPORT-HARNESS-ERROR (message, then code), so the
message-or-code lambda every family used to copy is written once.  DOCUMENTATION
is passed through.  Each definition is also recorded in
*HARNESS-ERROR-REGISTRY* for the runtime conformance test."
  (unless (or code abstract no-outcome dynamic-code)
    (error "DEFINE-HARNESS-ERROR ~s needs :CODE, :ABSTRACT T, :NO-OUTCOME T, or :DYNAMIC-CODE T"
           name))
  (when (and code (or abstract no-outcome dynamic-code))
    (error "DEFINE-HARNESS-ERROR ~s: :CODE cannot be combined with :ABSTRACT/:NO-OUTCOME/:DYNAMIC-CODE"
           name))
  (when (and (null code) message)
    (error "DEFINE-HARNESS-ERROR ~s: :MESSAGE without :CODE does not name a routable refusal"
           name))
  ;; A concrete class always gets both defaults: :MESSAGE NIL keeps the inherited
  ;; slot bound when a throw site supplies only a code, which is the shape the
  ;; families used before the macro existed.
  `(progn
     (define-condition ,name (,superclass)
       ,slots
       ,@(when code `((:default-initargs :code ,code :message ,message)))
       ,@(when documentation `((:documentation ,documentation)))
       (:report ,(or report 'report-harness-error)))
     (register-harness-error ',name ,code
                             ,(and (or abstract no-outcome) t)
                             ,(and dynamic-code t))
     ',name))

(defmethod describe-object ((condition harness.error) stream)
  "Describe CONDITION's routable code, message, and cause for the REPL.

The condition's report already carries the sentence, which is what `~a` prints;
this adds the two facts a debugger session reaches for first."
  (format stream "~&~a~%  code: ~a~%" condition (harness.error.code condition))
  (let ((cause (harness.error.cause condition)))
    (when cause
      (format stream "  cause: ~a~%" cause))))

;;; ---------------------------------------------------------------------------
;;; Canonical codes
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +context-window-exceeded-code+ "CONTEXT_WINDOW_EXCEEDED"
  :test #'equalp
  :documentation "Canonical code for a request rejected because its context window was exceeded.")

(alexandria:define-constant +quota-exceeded-code+ "QUOTA"
  :test #'equalp
  :documentation "Canonical code for an exhausted account quota or balance.")

(alexandria:define-constant +empty-response-code+ "EMPTY_RESPONSE"
  :test #'equalp
  :documentation "Canonical code for a completion that carried no content blocks at all.

Providers occasionally emit a degenerate completion, a terminal stop with zero
output.  An adapter classifies that as this failure instead of yielding an empty
assistant message, because an empty message silently ends the turn with nothing
for the user or the loop to act on.  The attempt produced nothing durable, so
retry policy treats it as safe to repeat.")

(alexandria:define-constant +invalid-credential-code+ "INVALID_CREDENTIAL"
  :test #'equalp
  :documentation "Canonical code for a credential supplied but unusable, malformed rather than absent.

Distinct from a missing credential because the fix differs, correct the stored
value rather than supply one.  Deliberately outside the default retryable set,
since a malformed credential fails identically on every attempt.")

(alexandria:define-constant +image-offload-required-code+ "IMAGE_OFFLOAD_REQUIRED"
  :test #'equalp
  :documentation "Canonical code for a request an image-capable route cannot send yet.

The failure's :OFFLOAD-IMAGES member names how many more of the oldest retained
occurrences must be offloaded before the same request fits the route's exact byte
accounting.")

;;; ---------------------------------------------------------------------------
;;; Reading provider wording
;;; ---------------------------------------------------------------------------

(defparameter +structured-context-overflow+
  (cl-ppcre:create-scanner
   "(?i)(?:^|[^a-z0-9])context[\\s_-](?:length|window)[\\s_-](?:exceed(?:ed|s)?|overflow(?:ed)?|limit[\\s_-]exceeded)(?:$|[^a-z0-9])")
  "Structured codes and plain phrases that explicitly name a context bound being exceeded.")

(defparameter +too-large-for-context+
  (cl-ppcre:create-scanner
   "(?i)\\b(?:request|prompt|input|messages?)\\s+(?:is\\s+|are\\s+)?too\\s+(?:large|long)\\s+for\\s+(?:(?:this|the)\\s+)?(?:model(?:'s)?\\s+)?context(?:\\s+window)?\\b")
  "Request-size wording that ties \"too large\" directly to model context capacity.")

(defparameter +exceeds-model-context+
  (cl-ppcre:create-scanner
   "(?i)\\b(?:input|prompt|request|messages?)\\b.{0,40}\\b(?:exceed(?:s|ed)?|overflows?|is\\s+larger\\s+than)\\b.{0,40}\\b(?:the\\s+)?(?:model(?:'s)?\\s+)?context(?:\\s+(?:length|window))?\\b")
  "\"Exceeds\" wording, safe only when its object is explicitly the model context.")

(defun is-context-window-exceeded-error (detail)
  "Whether DETAIL identifies a request exceeding the model context window.

DETAIL is a provider's error code, type, and message text joined into one
string, so a thrown and an in-band delivery style share one classifier."
  (not (null
        (or (cl-ppcre:scan +structured-context-overflow+ detail)
            (cl-ppcre:scan "(?i)\\b(?:maximum|max)(?:\\s+(?:allowed|supported))?\\s+context\\s+(?:length|window)\\b"
                           detail)
            (cl-ppcre:scan +too-large-for-context+ detail)
            (cl-ppcre:scan "(?i)\\b(?:input|prompt|request)\\s+(?:is\\s+)?too\\s+(?:long|large)\\s+for\\s+(?:this|the)\\s+model\\b"
                           detail)
            (cl-ppcre:scan +exceeds-model-context+ detail)))))

(defun is-quota-exceeded-error (detail)
  "Whether DETAIL identifies an exhausted account quota rather than a rate limit.

Only terminal quota, balance, credit, budget, or usage-limit wording counts; a
transient rate limit is a different failure with a different remedy."
  (not (null
        (or (cl-ppcre:scan "(?i)\\binsufficient[\\s_-]+(?:quota|balance|credits?)\\b" detail)
            (cl-ppcre:scan "(?i)\\b(?:quota|usage[\\s_-]+limit)[\\s_-]+(?:exceeded|exhausted|reached)\\b"
                           detail)
            (cl-ppcre:scan "(?i)\\bexceed(?:ed|s)?[\\s_-]+(?:(?:your|the)[\\s_-]+)?(?:current[\\s_-]+)?quota\\b"
                           detail)
            (cl-ppcre:scan "(?i)\\b(?:balance|credits?)[\\s_-]+(?:exhausted|depleted)\\b" detail)
            (cl-ppcre:scan "(?i)\\bout[\\s_-]+of[\\s_-]+(?:credits?|budget)\\b" detail)))))

;;; ---------------------------------------------------------------------------
;;; Rendering a chain
;;; ---------------------------------------------------------------------------

(defun %error-message (condition)
  "The text CONDITION reports, or its class name when it reports nothing.

The original substitutes `name` for an empty `message`; a CONDITION always prints
something, so the substitution is made explicit here for the same reason, that a
chain of blank frames helps nobody."
  (let ((message (if (typep condition 'harness.error)
                     (harness.error.message condition)
                     (princ-to-string condition))))
    (if (plusp (length message))
        message
        (string-downcase (class-name (class-of condition))))))

(defun %render-node (value)
  "The outermost text of VALUE alone, without its cause.

A condition reports itself, a plain plist naming a :MESSAGE renders that message,
which is how a structured failure that is not a condition reports itself, and
anything else renders through PRINC-TO-STRING."
  (cond ((typep value 'condition) (%error-message value))
        ((and (consp value) (stringp (getf value :message))) (getf value :message))
        (t (princ-to-string value))))

(defun error-chain (value)
  "Render VALUE and its full cause chain, outermost message first.

Diagnostic-surface rendering only, for messages, notices, and logs.  Never parse
the result; route on HARNESS.ERROR.CODE.  Each cause is appended after `: `,
skipped when it repeats the message verbatim, which is what a wrapper built as
`(error 'harness.error :message (princ-to-string value) :cause value)` would
otherwise produce twice.

A chain that returns to a node already on the active path renders
`<circular cause>` there.  PATH holds only the ancestors of the node being
rendered, so a cause shared by two wrappers still renders in full both times,
where a cycle does not.  The original threads one mutable set and removes each
entry on the way out; here the path is the recursion's argument.

The guard sits at every level, so a node whose own printing throws collapses to
`<unrenderable value>` while its ancestors still render."
  (labels ((render (current path)
             (if (member current path :test #'eql)
                 "<circular cause>"
                 (handler-case
                     (let* ((message (%render-node current))
                            (next (and (typep current 'harness.error)
                                       (harness.error.cause current)))
                            (cause-text (and next (render next (cons current path))))
                            (cause (if (or (null cause-text)
                                           (string= cause-text message))
                                       ""
                                       (concatenate 'string ": " cause-text))))
                       (concatenate 'string message cause))
                   (error () "<unrenderable value>")))))
    (render value '())))
