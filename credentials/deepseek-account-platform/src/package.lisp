;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.credentials.deepseek-account-platform
  (:use #:cl)
  (:export
   #:platform-auth-error
   #:platform-auth-error-code
   #:platform-origin
   #:browser-url
   #:platform-headers
   #:+reserved-header-names+
   #:parse-url
   #:sha256 #:base64url #:pkce-challenge #:random-pkce-value #:state-matches-p
   #:+base64url-alphabet+
   #:+callback-path+ #:parse-query #:callback-outcome
   #:project-profile #:project-wallets #:project-bonus #:project-bonuses
   #:detail-outcome
   #:+decimal-scanner+ #:+wallet-currencies+))
