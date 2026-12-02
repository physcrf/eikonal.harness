;;;; message.lisp --- message value types, identity, and construction
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/message.ts).
;;;;
;;;; One immutable message representation is shared by delivery, durable history,
;;;; and model requests, so the shapes below are what every boundary reads.
;;;;
;;;;   message  (:id "uuid" :role :user :content (BLOCK…) :source SOURCE)
;;;;   source   user    (:kind :user)
;;;;            plugin  (:kind :plugin :plugin "name"
;;;;                     [:form :snapshot :sections ((:name "…" :text "…") …)]
;;;;                     [:form :notice :summary "…"])
;;;;            model   (:kind :model :provider "…" :model "…"
;;;;                     [:replay-state X])
;;;;            tool    (:kind :tool :call-id "c1")
;;;;
;;;; Four differences from the original:
;;;;
;;;;   Immutability becomes a detached copy
;;;;     `deepFreeze` has no counterpart, because Common Lisp cannot make a
;;;;     value immutable; see EIKONAL.HARNESS.UTIL.VALUES, which drops it for the same
;;;;     reason.  What survives is the other half of `freezeMessage`, the
;;;;     `structuredClone` that detaches the caller's object, and that is what
;;;;     FREEZE-MESSAGE returns.
;;;;
;;;;   The copy is taken through the JSON boundary
;;;;     `structuredClone` refuses a function and accepts a Date; the snapshot in
;;;;     EIKONAL.HARNESS.UTIL.VALUES refuses both a function and anything else without a
;;;;     JSON spelling.  The messages this package builds hold strings, keywords,
;;;;     numbers, vectors, and plists, all of which qualify, so the narrower
;;;;     reading is not observable here and it is the one the durable log needs.
;;;;     A message that fails it signals rather than being silently flattened.
;;;;
;;;;   The summary bound counts characters, not UTF-16 code units
;;;;     `summary.length` is code units, so `slice(0, 119)` can cut a surrogate
;;;;     pair in half and leave a lone surrogate in the durable log, where it has
;;;;     no UTF-8 spelling.  A Common Lisp string is a sequence of characters, so
;;;;     the bound here cannot split one.  The difference is visible only for
;;;;     text carrying a character above U+FFFF within the last unit of the
;;;;     bound.
;;;;
;;;;   Role and source kind are keywords
;;;;     `role: 'user'` is `:role :user` and `source.kind` is `:kind :user`,
;;;;     which is how this port spells every closed union tag.

(in-package #:eikonal.harness.native.llm)

;;; ---------------------------------------------------------------------------
;;; Reading a message
;;; ---------------------------------------------------------------------------

(defgeneric message-id (message)
  (:documentation
   "The stable identity MESSAGE carries across every representation boundary."))

(defmethod message-id (message)
  (json-object-field message :id))

(defgeneric message-role (message)
  (:documentation
   "MESSAGE's provider-neutral conversation role.

One of :USER, :SYSTEM, :ASSISTANT, :DEVELOPER for a tool-update carrier, or — in a
native V4 transcript — :TOOL for the first-class answer to one tool call."))

(defmethod message-role (message)
  (json-object-field message :role))

(defgeneric message-content (message)
  (:documentation "The exact model-facing blocks MESSAGE carries."))

(defmethod message-content (message)
  (json-object-field message :content))

(defgeneric message-source (message)
  (:documentation "The producer attribution MESSAGE carries."))

(defmethod message-source (message)
  (json-object-field message :source))

(defun message-source-kind (source)
  "Who produced SOURCE's message, :USER, :PLUGIN, :MODEL, or :TOOL."
  (getf source :kind))

(defun message-source-plugin (source)
  "The plugin name a :PLUGIN SOURCE carries."
  (getf source :plugin))

(defun message-source-provider (source)
  "The provider route a :MODEL SOURCE names."
  (getf source :provider))

(defun message-source-model (source)
  "The provider model id a :MODEL SOURCE names."
  (getf source :model))

(defun message-source-replay-state (source)
  "The adapter-private replay state a :MODEL SOURCE carries, or NIL."
  (getf source :replay-state))

(defun message-source-call-id (source)
  "The call id a :TOOL SOURCE correlates with."
  (getf source :call-id))

(defun message-source-form (source)
  "What kind of information a producer-supplied SOURCE declares, or NIL.

Kind answers who produced this; form answers what kind of thing it is, and the
two axes are independent.  The vocabulary is semantic, never visual: a consumer
decides what a form looks like.  An absent form is the documented default,
presented as opaque content."
  (getf source :form))

(defun message-source-sections (source)
  "The named contributions a :SNAPSHOT-form SOURCE assembled, in order."
  (getf source :sections))

(defun message-source-summary (source)
  "The one-line account a :NOTICE-form SOURCE carries."
  (getf source :summary))

(defun context-snapshot-section-name (section)
  "The contributing subsystem a snapshot SECTION names."
  (getf section :name))

(defun context-snapshot-section-text (section)
  "The model-facing text a snapshot SECTION contributes, exactly as assembled."
  (getf section :text))

;;; ---------------------------------------------------------------------------
;;; Bounding a notice summary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +context-summary-max-chars+ 120
  :test #'equalp
  :documentation "Bound for a notice summary, which rides a collapsed transcript row.

The account is committed to the durable log while its inputs — task labels, goal
objectives, tool arguments — are caller text with no length of their own.")

(defun bound-context-summary (summary)
  "Return SUMMARY, ellipsized when it exceeds +CONTEXT-SUMMARY-MAX-CHARS+.

The ellipsis replaces the last character rather than being appended, so the
result is never longer than the bound."
  (if (<= (length summary) +context-summary-max-chars+)
      summary
      (concatenate 'string (subseq summary 0 (1- +context-summary-max-chars+)) "…")))

;;; ---------------------------------------------------------------------------
;;; Construction
;;; ---------------------------------------------------------------------------

(defun %detached (message)
  "Return a copy of MESSAGE that shares no structure with it.

MESSAGE has to survive the JSON boundary, which is the same requirement the
durable log imposes, so a message that cannot is refused here rather than at the
write.  See the file header for why this stands in for `structuredClone`."
  (multiple-value-bind (copy lossless) (eikonal.harness.util.values:snapshot-json-value message)
    (unless lossless
      (error 'message-not-lossless-error :message message))
    copy))

(defun freeze-message (message)
  "Detach MESSAGE from its caller, preserving the identity it already carries.

The original also freezes the result; Common Lisp cannot, so this returns a copy
whose structure is shared with nothing.  A caller that mutates the plist it
passed in cannot reach the returned message.  A typed message is already detached
by its constructor, so it answers itself."
  (check-type message message)
  (if (message-p message) message (%detached message)))

(defun create-message (role content source)
  "Create one identified message and detach it before publication.

ROLE is :USER, :SYSTEM, :ASSISTANT, or :DEVELOPER, CONTENT the model-facing
blocks, and
SOURCE the producer attribution.  The identity is a fresh version 4 uuid, which
is what the original's RANDOM-UUID minted through the same helper."
  (%detached (list :id (eikonal.harness.util.crypto:random-uuid)
                   :role role
                   :content content
                   :source source)))

(defun create-tool-message (call-id content is-error)
  "Create one identified native V4 tool-role message for CALL-ID.

The released V4 transcript carries a tool result as its own :TOOL message rather
than as a user message wrapping a `tool-result' block.  The call is stated once
as :TOOL-CALL-ID and once as the source the message is attributed to, so the two
cannot disagree, and IS-ERROR is stated only for a failed result — the same
optional member the released `tool/result' message carries."
  (let ((message (list :id (eikonal.harness.util.crypto:random-uuid)
                       :role :tool
                       :tool-call-id call-id
                       :content content
                       :source (list :kind :tool :call-id call-id))))
    (when is-error
      (setf message (append message (list :is-error t))))
    (%detached message)))

(defun create-developer-message (content source)
  "Create one identified developer-role message over CONTENT and SOURCE.

The developer role carries this port's tool-update records: an addition or a
removal block whose message id is what a folded tool history references."
  (decode-message (create-message :developer content source)))

(defun create-user-message (content source)
  "Create one identified user-role message over CONTENT and SOURCE."
  (decode-message (create-message :user content source)))

(defun create-assistant-message (content provider model &optional replay-state)
  "Create one identified assistant message over CONTENT.

PROVIDER and MODEL name the route that produced it, and REPLAY-STATE is the
adapter-private lossless-JSON state a later replay needs.  The role and the
source kind are fixed here rather than supplied, so a caller cannot create an
assistant message attributed to something other than a model.

A REPLAY-STATE of NIL records an absent member, which is the collapse every
optional member takes here.  No adapter can produce a NIL envelope to lose,
because a ReplayEnvelope is a plist."
  (let ((source (list :kind :model :provider provider :model model)))
    (when replay-state
      (setf source (append source (list :replay-state replay-state))))
    ;; The assembler and agent loop read the typed view; every wire boundary
    ;; (request, event data, seed) encodes it back.
    (decode-message (create-message :assistant content source))))

(defun create-system-message (text &optional plugin)
  "Create one identified system message holding the rendered prompt TEXT.

TEXT may be empty, which records \"no system prompt\" and projects to no wire
message, so the content is then an empty block list rather than a text block
holding nothing.

The source kind is the native V4 producer kind `:SYSTEM-PROMPT'; PLUGIN, when
given, is retained as an extra member so a caller that still knows which plugin
rendered the prompt does not lose that attribution.  The released v3 format wrote
`:KIND :PLUGIN :PLUGIN …' instead, and its migration rewrites one to the other."
  (decode-message
   (create-message :system
                   (if (zerop (length text))
                       (vector)
                       (vector (list :type :text :text text)))
                   (if plugin
                       (list :kind :system-prompt :plugin plugin)
                       (list :kind :system-prompt)))))

(defun create-tool-result-message (call-id content is-error)
  "Create one identified native V4 tool answer for CALL-ID.

CONTENT is the raw result blocks and IS-ERROR the outcome.  The answer is its own
:TOOL message — the V4 transcript no longer wraps it in a user message — and the
call identity is recorded once as :TOOL-CALL-ID and once as the source the message
is attributed to, so the two cannot disagree.

The failure member is spelled `:IS-ERROR', the released session format's own
field.  The Lisp-flavoured `:ERROR-P' this function used to write made the encoder
refuse every event that carried one, which ended the turn that produced it."
  (decode-message (create-tool-message call-id content is-error)))

(declaim
 (ftype (function (message) message) freeze-message)
 (ftype (function (keyword t t) list) create-message)
 (ftype (function (t t t) list) create-tool-message)
 ;; The four typed constructors answer a TYPED-MESSAGE; the result is spelled
 ;; the way SBCL normalizes a FUNCTION proclamation, which is what §4 rule 2 of
 ;; docs/type-conventions.md asks for.
 (ftype (function (t t) (values &optional typed-message &rest t))
        create-developer-message)
 (ftype (function (t t) (values &optional typed-message &rest t))
        create-user-message)
 (ftype (function (t t t &optional t) (values &optional typed-message &rest t))
        create-assistant-message)
 (ftype (function (string &optional t) (values &optional typed-message &rest t))
        create-system-message)
 (ftype (function (t t t) (values &optional typed-message &rest t))
        create-tool-result-message))

;;; ---------------------------------------------------------------------------
;;; Request-only user input
;;; ---------------------------------------------------------------------------

(defun make-request-user-input (content)
  "User CONTENT usable for one request only.

It carries no durable identity and no source: a request waterfall may add context a
Session never records, so the two shapes are deliberately distinct — `:ID' and
`:SOURCE' never appear, which is what makes an accidental log-and-replay impossible."
  (list :role :user :content content))

(defun request-user-input-p (message)
  "Whether MESSAGE is request-only user input rather than a durable message.

The shape is a user-role content with neither an identity nor a source; the original
spells those members `never`, so their absence is the test."
  (and (or (consp message) (message-p message))
       (eq (message-role message) :user)
       (null (message-id message))
       (null (message-source message))))

(defun validate-request-message (message)
  "MESSAGE validated as one entry of a request's message list.

A durable message must carry its identity; a request-only input must carry none.  A
message that names a source without an identity, or an identity that is not a string,
is neither, and is refused."
  (cond
    ((request-user-input-p message)
     (when (member :source message :test #'eq)
       (error "llm: a request-only user input carries no source"))
     message)
    ((and (or (consp message) (message-p message))
          (stringp (message-id message)))
     message)
    (t (error "llm: a request message needs either a durable id or the request-only user shape"))))
