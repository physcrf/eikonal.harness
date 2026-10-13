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
;;;;     value immutable; see DSH.UTIL.VALUES, which drops it for the same
;;;;     reason.  What survives is the other half of `freezeMessage`, the
;;;;     `structuredClone` that detaches the caller's object, and that is what
;;;;     FREEZE-MESSAGE returns.
;;;;
;;;;   The copy is taken through the JSON boundary
;;;;     `structuredClone` refuses a function and accepts a Date; the snapshot in
;;;;     DSH.UTIL.VALUES refuses both a function and anything else without a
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

(in-package #:dsh.llm.llm)

;;; ---------------------------------------------------------------------------
;;; Reading a message
;;; ---------------------------------------------------------------------------

(defun message-id (message)
  "The stable identity MESSAGE carries across every representation boundary."
  (getf message :id))

(defun message-role (message)
  "MESSAGE's provider-neutral conversation role, :USER, :SYSTEM, or :ASSISTANT."
  (getf message :role))

(defun message-content (message)
  "The exact model-facing blocks MESSAGE carries."
  (getf message :content))

(defun message-source (message)
  "The producer attribution MESSAGE carries."
  (getf message :source))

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

(defparameter +context-summary-max-chars+ 120
  "Bound for a notice summary, which rides a collapsed transcript row.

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
  (multiple-value-bind (copy lossless) (dsh.util.values:snapshot-json-value message)
    (unless lossless
      (error 'message-not-lossless-error :message message))
    copy))

(defun freeze-message (message)
  "Detach MESSAGE from its caller, preserving the identity it already carries.

The original also freezes the result; Common Lisp cannot, so this returns a copy
whose structure is shared with nothing.  A caller that mutates the plist it
passed in cannot reach the returned message."
  (%detached message))

(defun create-message (role content source)
  "Create one identified message and detach it before publication.

ROLE is :USER, :SYSTEM, or :ASSISTANT, CONTENT the model-facing blocks, and
SOURCE the producer attribution.  The identity is a fresh version 4 uuid, which
is what the original's RANDOM-UUID minted through the same helper."
  (%detached (list :id (dsh.util.crypto:random-uuid)
                   :role role
                   :content content
                   :source source)))

(defun create-user-message (content source)
  "Create one identified user-role message over CONTENT and SOURCE."
  (create-message :user content source))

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
    (create-message :assistant content source)))

(defun create-system-message (text plugin)
  "Create one identified system message holding the rendered prompt TEXT.

TEXT may be empty, which records \"no system prompt\" and projects to no wire
message, so the content is then an empty block list rather than a text block
holding nothing.  PLUGIN is the plugin that assembled the prompt."
  (create-message :system
                  (if (zerop (length text))
                      (vector)
                      (vector (list :type :text :text text)))
                  (list :kind :plugin :plugin plugin)))

(defun create-tool-result-message (call-id content is-error)
  "Create one identified tool-result message for CALL-ID.

CONTENT is the raw result blocks and IS-ERROR the outcome.  The call identity is
recorded twice, once as the source the message is attributed to and once as the
block that retains the correlation the model sees, and both are written from
this one argument so they cannot disagree.

The failure marker is spelled `:IS-ERROR', the released session format's own
field: the migration out of a released v0 log writes it, and the v2-to-v3 encoder
requires it beside a `tool/result' that states `error'.  It is the original's
`isError' in this port's kebab spelling, like `:TOOL-CALL-ID' beside it.  The
Lisp-flavoured `:ERROR-P' this function used to write made the encoder refuse
every event that carried one, which ended the turn that produced it."
  (create-user-message
   (vector (list :type :tool-result
                 :tool-call-id call-id
                 :content content
                 :is-error is-error))
   (list :kind :tool :call-id call-id)))
