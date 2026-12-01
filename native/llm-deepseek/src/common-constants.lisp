;;;; common-constants.lisp --- shared provider limits, the default catalog, and
;;;; the Messages endpoint policy
;;;;
;;;; Port of `common/defaults.ts`, `common/models.ts`, `common/file-id.ts`, and
;;;; `common/messages-api.ts`.  They are four short files that name constants and
;;;; one pure endpoint rule, so they share a compilation unit the way
;;;; EIKONAL.HARNESS.LLM.LLM's TYPES.LISP holds its vocabulary.
;;;;
;;;; Three differences from the original:
;;;;
;;;;   `file-id.ts` is not ported
;;;;     Its two exports are `Branded<…>` identity casts, which this port drops
;;;;     wherever it meets them.  Only one name is lost, and it is a collision
;;;;     rather than a decision: the brand constructor `DeepSeekFileScope` and
;;;;     `upload-index.ts`'s `deepSeekFileScope` digest both hyphenate to
;;;;     DEEPSEEK-FILE-SCOPE, and CL tells them apart by nothing.  The digest is
;;;;     the one with a caller, so it is the one that survives, in
;;;;     UPLOAD-INDEX.LISP.
;;;;
;;;;   The credential reference is a string
;;;;     `connection.apiKeyEnv` is a `CredentialRef`, which `dsh-credentials`
;;;;     mints with an identity cast.  That package is not ported, so the
;;;;     reference is the environment variable name it holds.
;;;;
;;;;   The endpoint rule is spelled out
;;;;     `messagesApiRoot` asks `new URL(base).pathname` whether the configured
;;;;     root already names a version.  This port has no URL parser, so the
;;;;     authority is skipped by hand; the configured root is validated as an
;;;;     HTTP(S) root with no credentials, query, or fragment, so there is
;;;;     nothing else for the parse to strip.

(in-package #:eikonal.harness.native.llm-deepseek)

;;; ---------------------------------------------------------------------------
;;; Shared provider limits
;;; ---------------------------------------------------------------------------

(defconstant +default-stream-idle-timeout-ms+ 300000
  "Default maximum idle interval while an adapter stream read is outstanding.")

(defconstant +default-context-window+ 1000000
  "Default combined request/response context capacity.")

(defconstant +default-max-tokens+ 256000
  "Default per-request output-token cap.")

(defconstant +default-max-inline-request-image-bytes+ 20971520
  "Default bound on accumulated base64 image payload after Files API fallback.

20 MiB, the original's `20 * 1024 * 1024`.")

(defconstant +default-image-offload-byte-quantum+ 67108864
  "Deterministic raw-byte removal step, 64 MiB.")

(defconstant +default-inline-image-offload-byte-quantum+ 10485760
  "Deterministic base64-byte removal step after Files API fallback, 10 MiB.")

(defconstant +default-image-offload-count-quantum+ 20
  "Deterministic image-count removal step.")

(defconstant +default-file-expiry-seconds+ 604800
  "Default explicit lifetime for uploaded images, seven days.")

(defconstant +default-file-refresh-margin-seconds+ 3600
  "Default proactive refresh window for indexed file ids, one hour.")

(defconstant +default-file-quota-cleanup-batch+ 100
  "Default number of oldest harness-owned files removed on quota recovery.")

(defconstant +default-files-api-timeout-ms+ 60000
  "Default deadline for resolving one request image through the Files API.")

(defconstant +max-safe-integer+ 9007199254740991
  "2^53-1, the largest integer JavaScript represents exactly as a Number.

The configuration schema bounds `maxTokens` by it, and the value is written out
rather than dropped the way EIKONAL.HARNESS.UTIL.TIMEOUT's timer ceiling was: a token count
above it is one a JavaScript consumer reads rounded, which is what the bound is
about.")

;;; ---------------------------------------------------------------------------
;;; The default catalog
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +default-models+ (vector
   (list :id "deepseek-flash"
         :name "DeepSeek-V41-Flash"
         :context-window +default-context-window+
         :input-modalities #(:text :image)
         :system-prompt-update :in-history)
   (list :id "deepseek-v4-pro"
         :name "DeepSeek-V4-Pro"
         :description
         (concatenate 'string
                      "Stronger agentic coding, knowledge, and difficult reasoning;"
                      " suited to complex or quality-critical tasks at higher cost.")
         :context-window +default-context-window+))
  :test #'equalp
  :documentation "Advisory official model entries; deployments may replace the catalog.

The entry's `imageMaxBytes` is not stated here, because
RESOLVE-ADAPTER-OPTIONS supplies the default for every image-capable entry as it
validates the catalog; see CONFIG.LISP.")

;;; ---------------------------------------------------------------------------
;;; The Messages endpoint policy
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +messages-files-beta+ "files-api-2025-04-14"
  :test #'equalp
  :documentation "Required opt-in for Messages file operations and file-referenced image requests.")

(defun %url-pathname (url)
  "The path part of URL, which the original reads through `new URL`.

The configured root is validated as an HTTP(S) root with no credentials, query,
or fragment, so everything after the authority is the path, and an absent path
is the empty string rather than `/`."
  (let* ((scheme (search "://" url))
         (start (if scheme (+ scheme 3) 0))
         (slash (position #\/ url :start start)))
    (if slash (subseq url slash) "")))

(defun messages-api-root (base-url)
  "The root beneath which Messages resources are exposed.

A configured root that already ends in `/v1` is used as it stands, so an
explicit provider version path is not duplicated.  Trailing slashes are removed
first, which is what makes `/v1/` count as a version path."
  (let ((base (string-right-trim "/" base-url)))
    (if (let ((path (%url-pathname base)))
          (and (>= (length path) 3) (string= "/v1" path :start2 (- (length path) 3))))
        base
        (concatenate 'string base "/v1"))))
