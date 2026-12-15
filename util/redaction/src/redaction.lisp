;;;; redaction.lisp --- credential redaction for persisted text and JSON
;;;;
;;;; The harness writes session events and headers as JSONL, and both tool
;;;; arguments and tool results can legitimately contain a credential: a command
;;;; line with `Authorization: Bearer ...', a fetched body that echoes an API key,
;;;; or a debugging line that printed an environment value.  The threat model's
;;;; log-leak row asks for those values not to be persisted.
;;;;
;;;; The pass has two halves:
;;;;
;;;;   REDACT-TEXT
;;;;     Replaces the literal values of secret-looking environment variables and
;;;;     common credential spellings with +REDACTED-TEXT+.  The literal pass runs
;;;;     first and longest value first, so a key that is also a substring of
;;;;     another value cannot leave a suffix behind.
;;;;   REDACT-JSON-VALUE
;;;;     Walks the decoded JSON value the session format produces (an object is a
;;;;     plist, an array a vector, a scalar a Lisp value) and returns a fresh
;;;;     tree with strings redacted.  It never mutates the value it was given.
;;;;     A string under a secret-named member is replaced whole, because a value
;;;;     named `password' is not useful even when it is too short to match a
;;;;     credential pattern.
;;;;
;;;; What this is not: a data-loss-prevention system.  It does not fetch secrets
;;;; from a vault, does not know every provider's key shape, and cannot redact a
;;;; value that was already persisted before this pass existed.  The environment
;;;; scan is the deployment's own process environment; a credential that only
;;;; exists in a file is not known to it.

(in-package #:eikonal.harness.util.redaction)

(alexandria:define-constant +redacted-text+ "[REDACTED]"
  :test #'string=
  :documentation "The marker a redacted value is replaced with.")

(alexandria:define-constant +minimum-secret-value-length+ 8
  :test #'=
  :documentation
  "The shortest environment value the scan redacts.  A shorter value would turn
ordinary prose into the marker far more often than it would hide a credential.")

(defparameter *redaction-secret-values* :environment
  "The literal values REDACT-TEXT removes, in addition to its credential patterns.

`:environment' asks for SECRET-ENVIRONMENT-VALUES, the process environment's own
secret-looking values, on each call.  A list replaces that scan; NIL disables it.
Callers that need a deterministic result bind this rather than depending on what
the process happens to have in its environment.")

;;; ---------------------------------------------------------------------------
;;; Environment values
;;; ---------------------------------------------------------------------------

(defparameter +secret-name-fragments+
  '("SECRET" "TOKEN" "PASSWORD" "PASSWD" "CREDENTIAL" "API_KEY" "APIKEY"
    "ACCESS_KEY" "PRIVATE_KEY" "AUTH_KEY")
  "Name fragments that make an environment variable look like it holds a secret.")

(defparameter +known-secret-environment-names+
  '("DEEPSEEK_API_KEY" "OPENAI_API_KEY" "ANTHROPIC_API_KEY" "GEMINI_API_KEY"
    "GROQ_API_KEY" "MISTRAL_API_KEY" "XAI_API_KEY" "AZURE_OPENAI_API_KEY"
    "DASHSCOPE_API_KEY" "MOONSHOT_API_KEY" "ZHIPUAI_API_KEY" "COHERE_API_KEY"
    "GITHUB_TOKEN" "GH_TOKEN" "HF_TOKEN" "HUGGING_FACE_HUB_TOKEN"
    "AWS_ACCESS_KEY_ID" "AWS_SECRET_ACCESS_KEY" "AWS_SESSION_TOKEN")
  "Known API-key environment names, named explicitly in case the fragment test
is ever narrowed.")

(defun secret-environment-variable-p (name)
  "Whether the environment variable NAME looks like it holds a secret."
  (let ((upper (string-upcase (or name ""))))
    (or (member upper +known-secret-environment-names+ :test #'string=)
        (some (lambda (fragment) (search fragment upper)) +secret-name-fragments+))))

(defun %environment-value (entry)
  "ENTRY as (values name value), or NIL when it is not a NAME=VALUE string."
  (when (and (stringp entry)
             (plusp (length entry)))
    (let ((equals (position #\= entry)))
      (when (and equals (plusp equals))
        (values (subseq entry 0 equals) (subseq entry (1+ equals)))))))

(defun secret-environment-values (&optional (environment (sb-ext:posix-environ)))
  "The values of the secret-looking variables in ENVIRONMENT.

ENVIRONMENT is a list of NAME=VALUE strings, by default the process's own
environment.  A value shorter than +MINIMUM-SECRET-VALUE-LENGTH+ is skipped.
Values are returned longest first, so a literal replacement cannot leave a
suffix of another value behind, and duplicates are removed."
  (let ((values '()))
    (dolist (entry environment)
      (multiple-value-bind (name value) (%environment-value entry)
        (when (and name
                   (secret-environment-variable-p name)
                   (>= (length value) +minimum-secret-value-length+)
                   (not (member value values :test #'string=)))
          (push value values))))
    (sort values #'> :key #'length)))

;;; ---------------------------------------------------------------------------
;;; Literal and pattern redaction
;;; ---------------------------------------------------------------------------

(defun %literal-replace (text needle replacement)
  "TEXT with every literal occurrence of NEEDLE replaced by REPLACEMENT."
  (cl-ppcre:regex-replace-all (cl-ppcre:quote-meta-chars needle) text replacement))

(defparameter +credential-patterns+
  (list
   (cons (cl-ppcre:create-scanner
          "\\bBearer\\s+[A-Za-z0-9._~+/=-]{8,}"
          :case-insensitive-mode t)
         (format nil "Bearer ~a" +redacted-text+))
   ;; OpenAI/DeepSeek-style keys, including the `sk-proj-...' shape.
   (cons (cl-ppcre:create-scanner "\\bsk-[A-Za-z0-9_-]{8,}") +redacted-text+)
   ;;; Stripe-style publishable/secret/restricted keys.
   (cons (cl-ppcre:create-scanner
          "\\b(?:sk|pk|rk)_(?:live|test)_[A-Za-z0-9]{8,}")
         +redacted-text+)
   ;; AWS access key ids.
   (cons (cl-ppcre:create-scanner "\\b(?:AKIA|ASIA)[A-Z0-9]{16}\\b")
         +redacted-text+)
   ;; GitHub tokens.
   (cons (cl-ppcre:create-scanner "\\bgh[pousr]_[A-Za-z0-9]{20,}\\b")
         +redacted-text+)
   ;; Slack tokens.
   (cons (cl-ppcre:create-scanner "\\bxox[abprs]-[A-Za-z0-9-]{10,}\\b")
         +redacted-text+)
   ;; Compact JWT spelling.
   (cons (cl-ppcre:create-scanner
          "\\beyJ[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}\\.[A-Za-z0-9_-]{10,}\\b")
         +redacted-text+))
  "Scanners and replacements for credential spellings without an environment value.")

(defun %active-secrets ()
  "The explicit values the current call should redact."
  (if (eq *redaction-secret-values* :environment)
      (secret-environment-values)
      *redaction-secret-values*))

(defun redact-text (text &key (secrets (%active-secrets)))
  "TEXT with credential values and spellings replaced by +REDACTED-TEXT+.

SECRETS defaults to the active environment scan (see
*REDACTION-SECRET-VALUES*).  Pass NIL to apply only the credential patterns.
The replacement is a fresh string; TEXT itself is not modified."
  (let ((result text))
    (dolist (secret secrets result)
      (when (and (stringp secret) (plusp (length secret)))
        (setf result (%literal-replace result secret +redacted-text+))))
    (dolist (pattern +credential-patterns+ result)
      (setf result (cl-ppcre:regex-replace-all (car pattern) result (cdr pattern))))))

;;; ---------------------------------------------------------------------------
;;; JSON values
;;; ---------------------------------------------------------------------------

(defparameter +secret-json-member-names+
  '("authorization" "proxy-authorization" "api-key" "api_key" "apikey"
    "x-api-key" "password" "passwd" "secret" "credential" "credentials"
    "client-secret" "client_secret" "private-key" "private_key"
    "access-key" "access_key" "secret-key" "secret_key")
  "Object member names whose string value is redacted whatever it holds.")

(defun %member-name (key)
  "KEY spelled as the lower-case member name the wire format writes."
  (string-downcase (if (symbolp key) (symbol-name key) (string key))))

(defun %secret-json-member-p (key)
  "Whether KEY names a value that is a credential by its position alone."
  (let ((name (%member-name key)))
    (or (member name +secret-json-member-names+ :test #'string=)
        (and (or (string= name "token")
                 (and (>= (length name) 6)
                      (or (string= "-token" name :start2 (- (length name) 6))
                          (string= "_token" name :start2 (- (length name) 6)))))))))

(defun %skip-key-p (key skip-keys)
  "Whether KEY is one of the member names SKIP-KEYS keeps verbatim."
  (let ((name (%member-name key)))
    (some (lambda (candidate) (string= name (%member-name candidate)))
          skip-keys)))

(defun %array-p (value)
  "Whether VALUE is a JSON array: a general vector rather than a string."
  (and (vectorp value) (not (stringp value))))

(defun %redact-under-secret-member (value)
  "VALUE with every string leaf replaced whole by +REDACTED-TEXT+."
  (cond
    ((stringp value)
     (if (zerop (length value)) value +redacted-text+))
    ((consp value)
     (loop for (key item) on value by #'cddr
           collect key
           collect (%redact-under-secret-member item)))
    ((%array-p value)
     (let ((out (make-array (length value))))
       (dotimes (index (length value) out)
         (setf (aref out index)
               (%redact-under-secret-member (aref value index))))))
    (t value)))

(defun redact-json-value (value &key (secrets (%active-secrets)) skip-keys)
  "VALUE with credential strings redacted, as a fresh tree.

An object is a plist, an array a general vector.  Member names in SKIP-KEYS are
kept verbatim (the session header reserves its identity fields this way).  A
string under a secret-named member is replaced whole; every other string goes
through REDACT-TEXT.  VALUE is never mutated."
  (cond
    ((stringp value) (redact-text value :secrets secrets))
    ((consp value)
     (loop for (key item) on value by #'cddr
           collect key
           collect (cond
                     ((%skip-key-p key skip-keys) item)
                     ((%secret-json-member-p key)
                      (%redact-under-secret-member item))
                     (t (redact-json-value item :secrets secrets
                                               :skip-keys skip-keys)))))
    ((%array-p value)
     (let ((out (make-array (length value))))
       (dotimes (index (length value) out)
         (setf (aref out index)
               (redact-json-value (aref value index) :secrets secrets
                                                       :skip-keys skip-keys)))))
    (t value)))
