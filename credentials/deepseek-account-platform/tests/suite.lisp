;;;; suite.lisp --- the platform validators

(in-package #:eikonal.harness.credentials.deepseek-account-platform/tests)

(def-suite platform-suite :description "The DeepSeek account platform validators.")

(in-suite platform-suite)

(defun refusal-of (thunk)
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

(defun code-of (thunk)
  (handler-case (progn (funcall thunk) nil)
    (platform-auth-error (condition) (platform-auth-error-code condition))))

(test an-origin-must-be-https-with-no-path-or-user-information
  (is (equal "https://platform.example"
             (platform-origin "https://PLATFORM.example/")))
  (is (equal "https://platform.example:8443"
             (platform-origin "https://platform.example:8443/")))
  ;; The loopback HTTP opt-in is explicit.
  (is (equal "http://127.0.0.1:3000"
             (platform-origin "http://127.0.0.1:3000/" :allow-loopback-http t)))
  (is (search "platformOrigin must be"
              (refusal-of (lambda () (platform-origin "http://127.0.0.1:3000/")))))
  ;; A remote host is never allowed over HTTP.
  (is (search "platformOrigin must be"
              (refusal-of (lambda () (platform-origin "http://platform.example/"
                                                      :allow-loopback-http t)))))
  ;; A path, query, fragment, or credentials are not part of an origin.
  (dolist (value '("https://platform.example/auth" "https://platform.example/?x=1"
                   "https://platform.example/#frag" "https://user:pass@platform.example/"))
    (is (search "platformOrigin must be" (refusal-of (lambda () (platform-origin value)))))))

(test a-browser-destination-is-checked-against-the-configured-origin
  (is (equal "https://platform.example/authorize?state=abc"
             (browser-url "https://platform.example/authorize?state=abc"
                          "https://platform.example" "/authorize")))
  ;; Another origin, another path, credentials, or a fragment are `protocol' failures.
  (is (equal "protocol"
             (code-of (lambda () (browser-url "https://evil.example/authorize"
                                              "https://platform.example" "/authorize")))))
  (is (equal "protocol"
             (code-of (lambda () (browser-url "https://platform.example/other"
                                              "https://platform.example" "/authorize")))))
  (is (equal "protocol"
             (code-of (lambda () (browser-url "https://user@platform.example/authorize"
                                              "https://platform.example" "/authorize")))))
  (is (equal "protocol"
             (code-of (lambda () (browser-url "https://platform.example/authorize#x"
                                              "https://platform.example" "/authorize"))))))

(test a-rewritten-destination-keeps-the-configured-origin
  (is (equal "https://dev.example/authorize?state=abc"
             (browser-url "https://platform.example/authorize?state=abc"
                          "https://dev.example" "/authorize" :rewrite-origin t)))
  ;; The path rule still applies.
  (is (equal "protocol"
             (code-of (lambda () (browser-url "https://platform.example/other"
                                              "https://dev.example" "/authorize"
                                              :rewrite-origin t))))))

(test deployment-headers-cannot-take-the-provider-ones
  (is (equal '(("x-client" . "dsh"))
             (platform-headers (list (cons "X-Client" "dsh")))))
  ;; Reserved names, duplicates, and unrepresentable names are refused.
  (dolist (name '("Authorization" "x-dsh-auth-token" "Host" "content-type"))
    (is (search "reserved or duplicate"
                (refusal-of (lambda () (platform-headers (list (cons name "x"))))))))
  (is (search "reserved or duplicate"
              (refusal-of (lambda () (platform-headers (list (cons "X-A" "1")
                                                             (cons "x-a" "2")))))))
  (is (search "invalid header"
              (refusal-of (lambda () (platform-headers (list (cons "bad name" "1"))))))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'platform-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness DeepSeek account platform Common Lisp port~%"
            passed)
    (unless passed
      (error "The account platform test suite failed."))
    passed))

;;; ---------------------------------------------------------------------------
;;; PKCE
;;;

(defun hex-of (bytes)
  (string-downcase (format nil "~{~2,'0x~}" (coerce bytes 'list))))

(test sha256-matches-its-published-vectors
  (is (equal "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
             (hex-of (sha256 (make-array 0 :element-type '(unsigned-byte 8))))))
  (is (equal "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
             (hex-of (sha256 (map '(vector (unsigned-byte 8)) #'char-code "abc")))))
  (is (equal "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
             (hex-of (sha256 (map '(vector (unsigned-byte 8)) #'char-code
                                  "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"))))))

(test base64url-has-no-padding-and-is-url-safe
  (is (equal "" (base64url (make-array 0 :element-type '(unsigned-byte 8)))))
  (is (equal "YQ" (base64url (map '(vector (unsigned-byte 8)) #'char-code "a"))))
  (is (equal "YWI" (base64url (map '(vector (unsigned-byte 8)) #'char-code "ab"))))
  (is (equal "YWJj" (base64url (map '(vector (unsigned-byte 8)) #'char-code "abc"))))
  ;; Bytes that would be `+' and `/` in standard base64 are `-' and `_' here.
  (is (equal "-_-_" (base64url (vector #xfb #xff #xbf)))))

(test the-challenge-is-the-rfc-7636-vector
  (is (equal "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
             (pkce-challenge "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"))))

(test a-state-comparison-is-exact
  (is (state-matches-p "abc" "abc"))
  (is (not (state-matches-p "abc" "abd")))
  (is (not (state-matches-p "abc" "ab")))
  (is (not (state-matches-p "abc" "")))
  (is (not (state-matches-p "abc" nil))))

(test a-random-value-is-thirty-two-base64url-characters
  (let ((counter 0))
    (let ((value (random-pkce-value (lambda () (mod (incf counter) 256)))))
      ;; 32 bytes encode as 43 base64url characters without padding.
      (is (= 43 (length value)))
      (is (every (lambda (character)
                   (or (alphanumericp character)
                       (find character "-_")))
                 value)))))

;;; ---------------------------------------------------------------------------
;;; The browser callback
;;;

(test a-query-keeps-its-duplicates
  (is (equal '(("code" . "c") ("state" . "s"))
             (parse-query "code=c&state=s")))
  (is (equal '(("state" . "a") ("state" . "b"))
             (parse-query "state=a&state=b")))
  (is (null (parse-query nil))))

(test a-well-formed-callback-answers-its-code
  (let ((outcome (callback-outcome "GET" "/oauth/callback"
                                   (parse-query "code=the-code&state=the-state")
                                   "the-state")))
    (is (equal 200 (getf outcome :status)))
    (is (equal "the-code" (getf outcome :code)))))

(test a-malformed-callback-is-a-bad-request
  (flet ((outcome (method path query &key (expected "the-state"))
           (callback-outcome method path (parse-query query) expected)))
    ;; Another method or path.
    (is (equal 400 (getf (outcome "POST" "/oauth/callback" "code=c&state=the-state") :status)))
    (is (equal 400 (getf (outcome "GET" "/other" "code=c&state=the-state") :status)))
    ;; A missing or different state.
    (is (equal 400 (getf (outcome "GET" "/oauth/callback" "code=c") :status)))
    (is (equal 400 (getf (outcome "GET" "/oauth/callback" "code=c&state=wrong") :status)))
    ;; No code, or more than one of either parameter.
    (is (equal 400 (getf (outcome "GET" "/oauth/callback" "state=the-state") :status)))
    (is (equal 400 (getf (outcome "GET" "/oauth/callback"
                                  "code=c&code=d&state=the-state") :status)))
    (is (equal 400 (getf (outcome "GET" "/oauth/callback"
                                  "code=c&state=the-state&state=the-state") :status)))))

(test a-late-or-repeated-callback-is-gone
  (let ((query (parse-query "code=c&state=the-state")))
    (is (equal 410 (getf (callback-outcome "GET" "/oauth/callback" query "the-state"
                                           :aborted-p t) :status)))
    (is (equal 410 (getf (callback-outcome "GET" "/oauth/callback" query "the-state"
                                           :callback-p t) :status)))
    (is (equal 410 (getf (callback-outcome "GET" "/oauth/callback" query "the-state"
                                           :phase :exchanging) :status)))))

;;; ---------------------------------------------------------------------------
;;; The profile and wallet projections
;;;

(test a-profile-projects-only-what-the-ui-shows
  (let ((profile (project-profile
                  (list "id" "u1" "email" "a@example.com"
                        "id_profile" (list "name" "Ada" "picture" "https://img/x.png")))))
    (is (equal "u1" (getf profile :id)))
    (is (equal "Ada" (getf profile :name)))
    (is (equal "https://img/x.png" (getf profile :avatar-url)))
    (is (equal "a@example.com" (getf profile :contact))))
  ;; A missing identity and a null id project as NIL, and the contact falls back.
  (let ((profile (project-profile (list "id" :null "email" "a@example.com"
                                        "mobile" "" "mobile_number" "12345"))))
    (is (null (getf profile :id)))
    (is (null (getf profile :name)))
    (is (null (getf profile :avatar-url)))
    (is (equal "12345" (getf profile :contact))))
  ;; A payload without an email is not a profile.
  (is (equal "protocol"
             (code-of (lambda () (project-profile (list "id" "u1")))))))

(test a-wallet-projection-checks-currency-and-decimal-grammar
  (let ((wallets (project-wallets
                  (list "normal_wallets" (vector (list "currency" "CNY" "balance" "12.50")
                                                 (list "currency" "USD" "balance" "0E-16"))
                        "bonus_wallets" (vector)))))
    (is (equal '("CNY" "USD")
               (mapcar (lambda (wallet) (getf wallet :currency))
                       (getf wallets :normal-wallets))))
    (is (equal "0E-16" (getf (second (getf wallets :normal-wallets)) :balance)))
    (is (null (getf wallets :bonus-wallets))))
  ;; An unknown currency or a non-decimal balance is the protocol failure.
  (is (equal "protocol"
             (code-of (lambda () (project-wallets
                                  (list "normal_wallets" (vector (list "currency" "EUR" "balance" "1"))
                                        "bonus_wallets" (vector)))))))
  (is (equal "protocol"
             (code-of (lambda () (project-wallets
                                  (list "normal_wallets" (vector (list "currency" "CNY" "balance" "12,5"))
                                        "bonus_wallets" (vector))))))))

(test a-bonus-projection-defaults-its-optional-presentation
  (let ((bonus (project-bonus (list "order_id" "o1" "msg" "hello"))))
    (is (equal "o1" (getf bonus :order-id)))
    (is (equal "hello" (getf bonus :message)))
    (is (equal "" (getf bonus :expires-at)))
    (is (null (getf bonus :title))))
  ;; Declared metadata travels through.
  (let ((bonus (project-bonus (list "order_id" "o1" "msg" "hello" "title" "Gift"
                                    "amount" "5" "currency" "CNY"
                                    "campaign" (list "id" "c1") "granted_at" "2024-01-02"))))
    (is (equal "Gift" (getf bonus :title)))
    (is (equal "5" (getf bonus :amount)))
    (is (equal "c1" (getf (getf bonus :campaign) "id")))
    (is (equal "2024-01-02" (getf bonus :granted-at))))
  ;; Missing order or message is a protocol failure.
  (is (equal "protocol" (code-of (lambda () (project-bonus (list "order_id" "o1")))))))

(test a-detail-failure-is-never-a-zero-balance
  ;; A failed read answers `:failed'.
  (is (equal :failed (getf (detail-outcome (lambda () (error 'platform-auth-error :code "protocol")))
                           :status)))
  ;; An expired grant is re-signalled, not reported as a failed field.
  (is (equal "expired"
             (handler-case (progn (detail-outcome (lambda () (error 'platform-auth-error :code "expired"))) nil)
               (platform-auth-error (condition) (platform-auth-error-code condition))))))
