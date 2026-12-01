;;;; index.lisp --- API-key authentication for the official DeepSeek route
;;;;
;;;; Port of `packages/llm/llm-deepseek-api-key/src/index.ts' and `config.ts'.
;;;;
;;;; Differences from the original:
;;;;   There is no volatile accessor
;;;;     The original's `apiKeyEnv' is a `Volatile<string>' read through `.get()'.
;;;;     This port's configuration generation is a plain plist, so `PLAIN-OPTIONS'
;;;;     is the same merge over the value it carries.
;;;;   Credential resolution is a supplied function
;;;;     The original reads `ctx.get("credentials")'.  `RESOLVE-API-KEY' takes a
;;;;     resolver (`(LAMBDA (REF) VALUE-OR-NIL)') and an environment lookup, so the
;;;;     order the original states — credentials first, launching environment as the
;;;;     fallback — is testable without either service.
;;;;   Registration is data
;;;;     `PROVIDER-REGISTRATION' is the descriptor the LLM registry records; mounting
;;;;     it is the composition's job.

(in-package #:eikonal.harness.llm.llm-deepseek-api-key)

(alexandria:define-constant +provider+ "deepseek-official"
  :test #'equalp
  :documentation "The provider route this package authenticates.")

(alexandria:define-constant +display-name+ "DeepSeek"
  :test #'equalp
  :documentation "The provider's model-facing name.")

(alexandria:define-constant +plugin-name+ "llm-deepseek-api-key"
  :test #'equalp
  :documentation "The plugin's own name, which doubles as its settings namespace.")

(defun plain-options (config)
  "CONFIG resolved to the detached inputs the adapter resolver takes.

CONFIG is the plugin's configuration plist; `:API-KEY-ENV' defaults to
`DEEPSEEK_API_KEY' here, which is the original's schema default."
  (let ((copy (copy-list config)))
    (unless (getf copy :api-key-env)
      (setf (getf copy :api-key-env) +default-api-key-env+))
    copy))

(defun missing-credential-message (ref)
  "The refusal a route with no API key answers.

The text is the original's: it names the credentials service, the environment
variable, and the provider route."
  (format nil "llm-deepseek: no API key for provider route ~s; store ~a through the credentials service (the web Models page writes it), or export ~a in the launching environment"
          +provider+ ref ref))

(defun resolve-api-key (connection &key credentials environment)
  "The API key CONNECTION's credential reference resolves to.

CREDENTIALS is a resolver of the reference answering a value or NIL; ENVIRONMENT is
a lookup of a variable name answering a value or NIL.  The credentials service wins
when it answers; otherwise a non-empty launching-environment value is used.  With
neither, signals the MISSING_CREDENTIAL refusal."
  (let* ((ref (or (connection-api-key-env connection) +default-api-key-env+))
         (from-credentials (and credentials (funcall credentials ref))))
    (cond
      (from-credentials
       ;; The original asserts usability here; this port's resolver already answers
       ;; only usable values, so the assertion is the type check below.
       (unless (and (stringp from-credentials) (plusp (length from-credentials)))
         (error 'eikonal.harness.native.llm:llm-error
                :code "MISSING_CREDENTIAL"
                :message (missing-credential-message ref)))
       from-credentials)
      (t
       (let ((ambient (and environment (funcall environment ref))))
         (if (and (stringp ambient) (plusp (length ambient)))
             ambient
             (error 'eikonal.harness.native.llm:llm-error
                    :code "MISSING_CREDENTIAL"
                    :message (missing-credential-message ref))))))))

(defun authentication-headers (connection &key credentials environment)
  "The headers one request to CONNECTION's route carries."
  (list (cons "x-api-key" (resolve-api-key connection
                                           :credentials credentials
                                           :environment environment))))

(defun provider-registration (&key (settings-ns +plugin-name+))
  "The descriptor the LLM registry records for this provider."
  (list :provider +provider+
        :display-name +display-name+
        :settings-ns settings-ns
        :settings-path (vector)))
