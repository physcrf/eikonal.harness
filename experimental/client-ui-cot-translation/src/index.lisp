;;;; index.lisp --- reasoning translation's accepted preferences
;;;;
;;;; Port of `packages/experimental/client-ui-cot-translation/src/preferences.ts' and the
;;;; selection rules of its controller: which providers and languages a deployment and a
;;;; browser draft may name, and how one request is resolved against them.
;;;;
;;;; Differences from the original:
;;;;   The rules are functions
;;;;     The original checks them through schemastery and inline controller code.  Here
;;;;     the pattern, the provider list, the default resolution, and the request
;;;;     resolution are separate functions, so the browser draft and the Host
;;;;     configuration can be judged by the same code — which is what the original's
;;;;     shared `preferences.ts' exists for.
;;;;   A failure is a plist
;;;;     The controller reports `cotTranslation/failed' with a fixed message through a
;;;;     RemoteError; `TRANSLATION-FAILURE' answers that pair.

(in-package #:eikonal.harness.experimental.client-ui-cot-translation)

(defparameter +provider-preferences+
  '("bing" "google" "deepseek-account" "deepseek-official")
  "The translation providers a preference may name.")

(defparameter +language-preference-pattern+
  "^(?:auto|[a-zA-Z]{2,8}(?:-[a-zA-Z0-9]{1,8})*)$"
  "The language preference grammar: `auto', or a code with optional subtags.")

(defparameter +language-scanner+
  (ppcre:create-scanner +language-preference-pattern+)
  "The compiled language preference grammar.")

(defun language-preference-p (value)
  "Whether VALUE is an accepted language preference."
  (and (stringp value) (ppcre:scan +language-scanner+ value)))

(defun provider-preference-p (value)
  "Whether VALUE names an accepted translation provider."
  (and (stringp value) (member value +provider-preferences+ :test #'equal)))

(defun resolve-cot-translation-config (config)
  "CONFIG resolved to the accepted preferences.

The defaults are the shipped ones — Bing, and `auto' following the browser locale — and
every stated value is judged here, so a settings page that bypasses schema validation
still cannot store a preference the controller would refuse."
  (let ((provider (or (getf config :provider) "bing"))
        (language (or (getf config :target-language) "auto")))
    (unless (provider-preference-p provider)
      (error "cot-translation: ~s is not a translation provider" provider))
    (unless (language-preference-p language)
      (error "cot-translation: ~s is not a language preference" language))
    (list :provider provider :target-language language)))

(defun resolve-selected-spec (request accepted)
  "REQUEST resolved to one translation spec, or refused.

REQUEST is `(:text … [:provider …] [:target-language …])' and ACCEPTED is the resolved
configuration.  A request may omit the provider — the accepted one is used — but may
not name another; a target language is checked only when the accepted preference is not
`auto', because `auto' means the browser locale decides."
  (let* ((provider (or (getf request :provider) (getf accepted :provider)))
         (target (getf accepted :target-language)))
    (unless (equal provider (getf accepted :provider))
      (error "Translation provider is not selected"))
    (when (and (not (equal target "auto"))
               (not (equal (getf request :target-language) target)))
      (error "Translation language is not selected"))
    (append (list :text (getf request :text) :provider provider)
            (when (getf request :target-language)
              (list :target-language (getf request :target-language)))
            (when (getf request :session-id)
              (list :session-id (getf request :session-id))))))

(defun translation-failure ()
  "The failure one translation reports, never carrying the source or the answer."
  (list :code "cotTranslation/failed" :message "Translation failed"))
