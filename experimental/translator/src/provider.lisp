;;;; provider.lisp --- the anonymous provider protocols
;;;;
;;;; Port of `packages/experimental/translator/src/{error,provider}.ts' minus the
;;;; network call: safe diagnostics, endpoint fingerprints, Chinese-tag
;;;; normalization, the two request shapes, and the two response parsers.
;;;;
;;;; Differences from the original:
;;;;   A request is a plist
;;;;     `{ url, init }' is `(:URL … :METHOD … :BODY … :CONTENT-TYPE …)'; the URL is a
;;;;     string with its query already assembled.
;;;;   Fetching is not ported
;;;;     `translateText' needs the host's HTTP client and the deadline seam; this
;;;;     module builds and validates the exchange up to that boundary.  See log.md.

(in-package #:eikonal.harness.experimental.translator)

(define-condition translation-error (error)
  ((code :initarg :code :reader translation-error-code)
   (message :initarg :message :reader translation-error-message))
  (:report (lambda (condition stream)
             (write-string (translation-error-message condition) stream)))
  (:documentation
   "Provider failure or configured request/response limit rejection.

The message never includes the submitted text or a response body."))

(defparameter +anonymous-protocols+ '("google" "bing")
  "The anonymous provider protocols this port serves.")

(defun %invalid-response (provider)
  (error 'translation-error :code "TRANSLATION_INVALID_RESPONSE"
                            :message (format nil "~a returned an invalid translation response" provider)))

(defun %normalized-endpoint (endpoint)
  "ENDPOINT with an empty query, which is what the fingerprint hashes."
  (let ((question (position #\? endpoint)))
    (if question (subseq endpoint 0 question) endpoint)))

(defun anonymous-recipe (provider config)
  "Identify anonymous request semantics without provider-specific language normalization.

Answers `[\"google-form-v1\"|\"bing-edge-v1\", sha256(endpoint)]' as a JSON string."
  (let ((endpoint (if (equal provider "google")
                      (getf config :google-endpoint)
                      (getf config :bing-endpoint))))
    (json-stringify
     (vector (if (equal provider "google") "google-form-v1" "bing-edge-v1")
             (sha256-hex (%normalized-endpoint endpoint))))))

(defun normalized-language (tag provider)
  "TAG normalized to the provider's own Chinese spelling, or unchanged."
  (let ((lower (string-downcase tag)))
    (cond
      ((member lower '("zh" "zh-cn" "zh-sg" "zh-hans") :test #'equal)
       (if (equal provider "google") "zh-CN" "zh-Hans"))
      ((member lower '("zh-tw" "zh-hk" "zh-mo" "zh-hant") :test #'equal)
       (if (equal provider "google") "zh-TW" "zh-Hant"))
      (t tag))))

(defun %url-encode (text)
  "TEXT percent-encoded the way a form or query value needs."
  (with-output-to-string (out)
    (loop for octet across (eikonal.harness.util.crypto:string-to-octets text)
          do (let ((character (code-char octet)))
               (if (or (alphanumericp character)
                       (find character "-._~" :test #'char=))
                   (write-char character out)
                   (format out "%~2,'0x" octet))))))

(defun request-for (spec config)
  "The request one anonymous provider receives.

SPEC is `(:PROVIDER … :TEXT … :SOURCE-LANGUAGE … :TARGET-LANGUAGE …)'."
  (let* ((provider (getf spec :provider))
         (source (normalized-language (getf spec :source-language) provider))
         (target (normalized-language (getf spec :target-language) provider)))
    (cond
      ((equal provider "google")
       (let ((endpoint (%normalized-endpoint (getf config :google-endpoint))))
         (list :method "POST"
               :url (format nil "~a?client=gtx&sl=~a&tl=~a&dt=t&q=~a"
                            endpoint (%url-encode source) (%url-encode target)
                            (%url-encode (getf spec :text)))
               :content-type "application/x-www-form-urlencoded"
               :body (format nil "client=gtx&sl=~a&tl=~a&dt=t&q=~a"
                             (%url-encode source) (%url-encode target)
                             (%url-encode (getf spec :text))))))
      ((equal provider "bing")
       (let* ((endpoint (%normalized-endpoint (getf config :bing-endpoint)))
              (from (when (not (equal source "auto"))
                      (format nil "from=~a&" (%url-encode source)))))
         (list :method "POST"
               :url (format nil "~a?~ato=~a&isEnterpriseClient=false"
                            endpoint (or from "") (%url-encode target))
               :content-type "application/json"
               :body (json-stringify (vector (getf spec :text))))))
      (t (error 'translation-error :code "TRANSLATION_INVALID_RESPONSE"
                                   :message "translation provider must be google or bing")))))

(defun translation-of (payload provider)
  "The translated text of one provider PAYLOAD, or the provider's invalid-response refusal."
  (unless (and (vectorp payload) (plusp (length payload)))
    (%invalid-response provider))
  (let ((first (aref payload 0)))
    (cond
      ((equal provider "google")
       (unless (and (vectorp first) (plusp (length first)))
         (%invalid-response provider))
       (with-output-to-string (out)
         (loop for segment across first
               do (unless (vectorp segment)
                    (%invalid-response provider))
                  (let ((text (aref segment 0)))
                    (unless (stringp text)
                      (%invalid-response provider))
                    (write-string text out)))))
      ((equal provider "bing")
       (unless (and (json-object-p first)
                    (vectorp (nth-value 0 (json-object-field first "translations")))
                    (plusp (length (nth-value 0 (json-object-field first "translations")))))
         (%invalid-response provider))
       (let* ((translations (nth-value 0 (json-object-field first "translations")))
              (translated (aref translations 0)))
         (unless (and (json-object-p translated)
                      (stringp (nth-value 0 (json-object-field translated "text"))))
           (%invalid-response provider))
         (nth-value 0 (json-object-field translated "text"))))
      (t (%invalid-response provider)))))

;;; ---------------------------------------------------------------------------
;;; Durable records
;;; ---------------------------------------------------------------------------

(defun %record-invalid ()
  (error 'translation-error :code "TRANSLATION_STORAGE_ERROR"
                            :message "Stored translation records are invalid or unavailable"))

(defun translation-request-data (value)
  "Validate one decoded request record.

Answers the plist with `provider'/`text'/`sourceLanguage'/`targetLanguage'/`recipe'
(and `metadata' when present), or the storage refusal."
  (unless (and (json-object-p value)
               (every (lambda (key)
                        (stringp (nth-value 0 (json-object-field value key))))
                      '("provider" "text" "sourceLanguage" "targetLanguage" "recipe"))
               (let ((metadata (nth-value 0 (json-object-field value "metadata"))))
                 (or (not (nth-value 1 (json-object-field value "metadata")))
                     (json-object-p metadata))))
    (%record-invalid))
  value)

(defun translation-identity-key (identity)
  "The durable identity of one translation: provider, text, both languages, and the recipe."
  (json-stringify
   (vector (getf identity :provider) (getf identity :text)
           (getf identity :source-language) (getf identity :target-language)
           (getf identity :recipe))))
