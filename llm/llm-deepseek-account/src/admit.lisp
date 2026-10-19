;;;; admit.lisp --- the account route's refusals
;;;;
;;;; Port of the `refuse', `resolveAuth', and `onRequestError' decisions in
;;;; `packages/llm/llm-deepseek-account/src/index.ts'.
;;;;
;;;; Differences from the original:
;;;;   The decisions are functions
;;;;     The original builds them inside `apply' around live services.  Here the
;;;;     session facts they need — the token, the request failure, the client version —
;;;;     are arguments, so each refusal is testable on its own.

(in-package #:eikonal.harness.llm.llm-deepseek-account)

(defparameter +provider-route+ "deepseek-account"
  "The provider route this package authenticates.")

(defparameter +token-header+ "x-dsh-auth-token"
  "Header carrying the account token on Messages, Files, and listing requests.")

(defparameter +account-quota-exceeded-code+ "ACCOUNT_QUOTA"
  "The code a quota failure becomes once the account service owns it.")

(defparameter +account-token-invalid-code+ "ACCOUNT_TOKEN_INVALID"
  "The code a rejected account token becomes.")

(defun refuse-model (model refusal client-version)
  "Refuse one model named by REFUSAL, or answer NIL when it may run.

An upgrade requirement and an unknown model are different failures: one names the
version to install, the other says this build does not support the model."
  (cond
    ((null refusal) nil)
    ((eq (getf refusal :kind) :upgrade-required)
     (error 'eikonal.harness.llm.llm:llm-error
            :code "CLIENT_UPGRADE_REQUIRED"
            :message (format nil "DeepSeek model ~s requires DeepSeek Harness ~a or later; current version is ~a"
                             model (getf refusal :required-version) client-version)))
    ((eq (getf refusal :kind) :unsupported)
     (error 'eikonal.harness.llm.llm:llm-error
            :code "MODEL_UNSUPPORTED"
            :message (format nil "DeepSeek model ~s is not supported by DeepSeek Harness; current version is ~a"
                             model client-version)))
    (t nil)))

(defun sign-in-required-error ()
  "The refusal an account request answers with no token."
  (error 'eikonal.harness.llm.llm:llm-error
         :code "ACCOUNT_SIGN_IN_REQUIRED"
         :message "Sign in to DeepSeek to use the account provider. The request destination must allow account authentication."))

(defun authentication (token)
  "The auth face one account request carries for TOKEN."
  (if (null token)
      (sign-in-required-error)
      (list :headers (list (cons +token-header+ token)))))

(defun map-request-error (code message status)
  "The failure an account request's error becomes, or NIL to keep it.

A quota failure belongs to the account service once it is signed in, and a 401 means
the token was rejected — the caller removes that token, and the removal's own failure
must never replace the inference failure."
  (cond
    ((equal code eikonal.harness.llm.llm:+quota-exceeded-code+)
     (list :code +account-quota-exceeded-code+ :message message :status status))
    ((eql status 401)
     (list :code +account-token-invalid-code+ :message message :status status))
    (t nil)))
