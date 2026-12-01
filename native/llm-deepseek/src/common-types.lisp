;;;; common-types.lisp --- the shared catalog and one resolution's connection facts
;;;;
;;;; Port of `common/types.ts`.  Upstream the file is types only, and a
;;;; TypeScript interface has no runtime presence, so what survives is the
;;;; vocabulary of keys: the shapes are written out once here and the accessors
;;;; below are what a reader uses in place of the original's property reads.
;;;;
;;;;   catalog model    (:id "deepseek-flash" [:name "…"] [:description "…"]
;;;;                      [:context-window 1000000] [:max-tokens 256000]
;;;;                      :input-modalities #(:text :image)
;;;;                      [:image-pixel-budget 262144 | :low] [:image-max-bytes N]
;;;;                      [:system-prompt-update :in-history])
;;;;   request defaults (:thinking :enabled | :disabled
;;;;                      [:reasoning-effort :off | :low | :high | :max])
;;;;   file policy      (:expires-after-seconds N :refresh-margin-seconds N
;;;;                      :quota-cleanup-batch N)
;;;;   connection       (:protocol :messages | :chat-completions
;;;;                      :base-url "https://…" :api-key-env "DEEPSEEK_API_KEY"
;;;;                      :defaults DEFAULTS :max-tokens N
;;;;                      :default-context-window N :models #(MODEL…)
;;;;                      :stream-idle-timeout-ms N :max-request-files-bytes N
;;;;                      :max-inline-request-image-bytes N
;;;;                      :max-images-per-request N :image-offload-byte-quantum N
;;;;                      :inline-image-offload-byte-quantum N
;;;;                      :image-offload-count-quantum N :files-api-timeout-ms N
;;;;                      :file-policy POLICY :retry-policy RETRY-POLICY)
;;;;   adapter options  (:options FN :resolve-api-key FN :resolve-user-id FN
;;;;                      [:on-replay-degrade FN] [:resolve-attachments FN]
;;;;                      [:resolve-image-access FN] [:resolve-files FN]
;;;;                      :prepare-extensions FN [:fetch FN])
;;;;
;;;; Five differences from the original:
;;;;
;;;;   The connection facts are detached and re-read
;;;;     `resolveAdapterOptions` produces one immutable generation and the
;;;;     adapter re-reads it per operation, which is what makes a configuration
;;;;     change reach the next request without re-registration.  The plist is
;;;;     that generation; a thunk answers it because the adapter asks once per
;;;;     operation.
;;;;
;;;;   `apiKeyEnv` is a string
;;;;     A `CredentialRef` is minted by an identity cast in a package this port
;;;;     does not have; see COMMON-CONSTANTS.LISP.
;;;;
;;;;   `retryPolicy` is EIKONAL.HARNESS.LLM.LLM's resolved policy
;;;;     It is the plist RESOLVE-RETRY-POLICY answers, not the raw configuration,
;;;;     because the registry captures it at registration and the plugin re-reads
;;;;     it only when it changes.
;;;;
;;;;   The image access bridge is one function
;;;;     `resolveImageAccess(attachments, ref)` reads
;;;;     `attachments.imageHostPath(ref)` and maps that host path into the tool
;;;;     execution world.  The attachment store is a package this port does not
;;;;     have, so the bridge takes the store value opaquely and the provider
;;;;     supplies the resolution; EIKONAL.HARNESS.LLM.LLM's
;;;;     RESOLVE-IMAGE-ATTACHMENT-ACCESS is what an implementation calls.
;;;;
;;;;   There is a `:fetch`
;;;;     The original calls the platform's `fetch`.  Here the transport is a
;;;;     value, so the options carry it and the adapter hands it to every request
;;;;     it makes; see HTTP.LISP.

(in-package #:eikonal.harness.native.llm-deepseek)

;;; ---------------------------------------------------------------------------
;;; The advisory catalog
;;; ---------------------------------------------------------------------------

(defun catalog-model-id (model)
  "The wire model id MODEL advertises."
  (getf model :id))

(defun catalog-model-name (model)
  "The selector label MODEL carries, or NIL when it states none."
  (getf model :name))

(defun catalog-model-description (model)
  "The optional selector detail MODEL carries for similar model variants."
  (getf model :description))

(defun catalog-model-context-window (model)
  "The combined request/response context capacity MODEL states, or NIL.

Absence means the deployment published no metadata, and the connection's default
capacity is used instead."
  (getf model :context-window))

(defun catalog-model-max-tokens (model)
  "The per-request output cap MODEL states, or NIL.

Absence falls back to the profile's MAX-TOKENS."
  (getf model :max-tokens))

(defun catalog-model-badge (model)
  "MODEL's selector badge, or NIL when it advertises none.

The value is `(:KIND :BADGE :TEXT TEXT :TONE TONE)': TEXT is one label or an alist
of language id to label, and TONE is one of `:NEUTRAL', `:INFO', `:SUCCESS', or
`:WARNING'.  Only a usable declaration reaches a catalog entry."
  (getf model :badge))

(defun catalog-model-input-modalities (model)
  "The request modalities MODEL accepts, as a vector of keywords.

RESOLVE-ADAPTER-OPTIONS always states this, defaulting to text only."
  (getf model :input-modalities))

(defun catalog-model-image-pixel-budget (model)
  "The total-pixel budget MODEL replaces the token grid with, or NIL.

The value is a positive integer, or :LOW for the provider's 512-by-512 preset.
Absence projects onto the published token grid."
  (getf model :image-pixel-budget))

(defun catalog-model-image-max-bytes (model)
  "The encoded-byte target MODEL applies to one request image, or NIL."
  (getf model :image-max-bytes))

(defun catalog-model-system-prompt-update (model)
  "Whether MODEL reads the latest system message as the effective system prompt.

:IN-HISTORY declares it; absence means only a leading system message is read."
  (getf model :system-prompt-update))

;;; ---------------------------------------------------------------------------
;;; Adapter-level request defaults
;;; ---------------------------------------------------------------------------

(defun request-defaults-thinking (defaults)
  "The deployment thinking policy DEFAULTS states, or NIL when it states none."
  (getf defaults :thinking))

(defun request-defaults-reasoning-effort (defaults)
  "The default thinking effort DEFAULTS states, or NIL when it states none."
  (getf defaults :reasoning-effort))

;;; ---------------------------------------------------------------------------
;;; The Files policy
;;; ---------------------------------------------------------------------------

(defun file-policy-expires-after-seconds (policy)
  "The explicit lifetime POLICY assigns to each uploaded image."
  (getf policy :expires-after-seconds))

(defun file-policy-refresh-margin-seconds (policy)
  "The remaining lifetime below which POLICY replaces an indexed file."
  (getf policy :refresh-margin-seconds))

(defun file-policy-quota-cleanup-batch (policy)
  "How many oldest harness-owned files POLICY deletes before one retry."
  (getf policy :quota-cleanup-batch))

;;; ---------------------------------------------------------------------------
;;; One resolution's connection facts
;;; ---------------------------------------------------------------------------

(defun connection-protocol (connection)
  "The wire protocol CONNECTION selects, :MESSAGES or :CHAT-COMPLETIONS."
  (getf connection :protocol))

(defun connection-base-url (connection)
  "The endpoint root CONNECTION uses, compatible with its protocol."
  (getf connection :base-url))

(defun connection-api-key-env (connection)
  "The credential reference CONNECTION resolves per request.

It travels with the endpoint on purpose: a request can never pair one
generation's URL with another generation's secret."
  (getf connection :api-key-env))

(defun connection-defaults (connection)
  "The request defaults CONNECTION applies to every call."
  (getf connection :defaults))

(defun connection-max-tokens (connection)
  "The default per-request output cap CONNECTION carries."
  (getf connection :max-tokens))

(defun connection-default-context-window (connection)
  "The context capacity CONNECTION uses for a model with no exact value."
  (getf connection :default-context-window))

(defun connection-models (connection)
  "The advisory catalog CONNECTION exposes to discovery consumers."
  (getf connection :models))

(defun connection-stream-idle-timeout-ms (connection)
  "The maximum provider idle time CONNECTION allows while a read is outstanding."
  (getf connection :stream-idle-timeout-ms))

(defun transport-failure-text (condition)
  "CONDITION rendered as the one-line detail a transport failure carries.

The cause is the only part of a transport failure that says WHY: a status the
provider answered with would have arrived as a response and been classified as a
provider error, so what reaches this wrapper is the socket, the TLS handshake, or
the library itself.  Attaching it to the condition and then dropping it left a
panel able to say only that the request failed, which is what made one real
outage unreadable from the outside.

The text is flattened to one line because these messages travel into a session log
and into the panel's one-line process row, and it is guarded because rendering a
condition's report is the one thing here that can itself signal."
  (let ((text (handler-case (princ-to-string condition)
                (error () (format nil "~s" condition)))))
    (substitute #\Space #\Newline (substitute #\Space #\Return text))))

(defun connection-idle-seconds (connection)
  "CONNECTION's stream idle bound in the seconds the transport states bounds in.

`streamIdleTimeoutMs' is milliseconds because the original measures with
`Date.now()'; the host transport's seam carries the same bound as seconds, and
this is the one place the two units meet.  The value travels to the transport as
the request's `:IDLE-TIMEOUT-SECONDS', which is what makes the bound silence
between chunks rather than the length of the whole answer: a long generation that
keeps arriving must not be interrupted, and one that stops arriving must be."
  (/ (connection-stream-idle-timeout-ms connection) 1000))

(defun connection-max-request-files-bytes (connection)
  "The accumulated file-referenced image bytes CONNECTION admits per request."
  (getf connection :max-request-files-bytes))

(defun connection-max-inline-request-image-bytes (connection)
  "The accumulated base64 payload CONNECTION admits after Files API fallback."
  (getf connection :max-inline-request-image-bytes))

(defun connection-max-images-per-request (connection)
  "The number of represented images CONNECTION admits per request."
  (getf connection :max-images-per-request))

(defun connection-image-offload-byte-quantum (connection)
  "The raw-byte removal step CONNECTION applies past its file bound."
  (getf connection :image-offload-byte-quantum))

(defun connection-inline-image-offload-byte-quantum (connection)
  "The base64-byte removal step CONNECTION applies past its inline bound."
  (getf connection :inline-image-offload-byte-quantum))

(defun connection-image-offload-count-quantum (connection)
  "The image-count removal step CONNECTION applies past its count bound."
  (getf connection :image-offload-count-quantum))

(defun connection-files-api-timeout-ms (connection)
  "The maximum duration of one request-image Files API resolution."
  (getf connection :files-api-timeout-ms))

(defun connection-file-policy (connection)
  "The upload expiry, refresh, and quota-recovery policy CONNECTION carries."
  (getf connection :file-policy))

(defun connection-retry-policy (connection)
  "The provider-owned model-request retry policy CONNECTION carries, resolved."
  (getf connection :retry-policy))

;;; ---------------------------------------------------------------------------
;;; The operation-local hooks the registering plugin owns
;;; ---------------------------------------------------------------------------

(defun adapter-options-options (options)
  "The thunk OPTIONS answers the current connection facts with.

It is called once per operation, which is what makes a configuration change
reach the next request."
  (getf options :options))

(defun adapter-options-resolve-api-key (options)
  "The function OPTIONS resolves one request's bearer token with.

It is called with the connection snapshot, never re-reading it, so the key can
only ever come from the same resolution as the endpoint it is sent to."
  (getf options :resolve-api-key))

(defun adapter-options-resolve-user-id (options)
  "The function OPTIONS answers the harness-home anonymous id with."
  (getf options :resolve-user-id))

(defun adapter-options-on-replay-degrade (options)
  "The function OPTIONS reports unusable native Messages replay metadata with, or NIL.

It receives a plist carrying :PROVIDER, :MODEL, and :REASON, and never any
message content or signature."
  (getf options :on-replay-degrade))

(defun adapter-options-resolve-attachments (options)
  "The function OPTIONS answers the current durable attachment service with, or NIL.

The service value is opaque here, because the attachment store is a package this
port does not have; absence rejects image input."
  (getf options :resolve-attachments))

(defun adapter-options-resolve-image-access (options)
  "The function OPTIONS bridges one attachment reference into the tool execution world.

It is called with the store and the reference and answers an image-access plist
or NIL."
  (getf options :resolve-image-access))

(defun adapter-options-resolve-files (options)
  "The function OPTIONS answers the process-wide upload reuse store with, or NIL."
  (getf options :resolve-files))

(defun adapter-options-prepare-extensions (options)
  "The function OPTIONS prepares the official API's plugin-contributed fields with."
  (getf options :prepare-extensions))

(defun adapter-options-fetch (options)
  "The transport OPTIONS makes its requests with, or NIL for NO-HTTP-TRANSPORT."
  (getf options :fetch))

;;; ---------------------------------------------------------------------------
;;; The attachment-store seam
;;; ---------------------------------------------------------------------------

(defgeneric attachment-store-read-image-request (store ref target)
  (:documentation
   "The normalized request bytes STORE holds for image REF at one TARGET.

The answer is a request-version plist carrying :VARIANT-ID, :ATTACHMENT, :DATA,
:MEDIA-TYPE, :BYTES, :WIDTH, :HEIGHT, :DEPTH, :SPACE, and :HAS-ALPHA.  TARGET is
the :WIDTH, :HEIGHT, and :MAX-BYTES one route chose.

The attachment store upstream is a package this port does not have, and this
package must not depend on it, so the one operation image input needs is consumed
through a generic function and a provider writes the method.  The default signals
rather than answering NIL, because a store that cannot produce request bytes
cannot serve image input at all; the original calls `readImageRequest` and lets
the provider's own failure escape.")
  (:method ((store t) ref target)
    (declare (ignore ref target))
    (error 'attachment-store-read-error :store store)))

;;; The request purpose
;;; ---------------------------------------------------------------------------

(defun purpose-named-p (options name)
  "Whether OPTIONS' :PURPOSE names NAME, accepting either spelling.

Upstream the purpose is an open string vocabulary and the adapter compares it to
the literal `\"compaction\"' or `\"session-title\"'.  Producers in this port follow
that and pass the wire string, while adapter callers (tests, plugins) name a
purpose with a keyword.  Comparing case-insensitively keeps both spellings
working, and comparing by name rather than by interning either side keeps the
vocabulary open."
  (let ((purpose (getf options :purpose)))
    (typecase purpose
      (string (string-equal purpose name))
      (symbol (string-equal (symbol-name purpose) name))
      (t nil))))
