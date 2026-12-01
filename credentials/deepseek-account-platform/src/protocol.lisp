;;;; protocol.lisp --- the platform's URL and header validation
;;;;
;;;; Port of the validation half of
;;;; `packages/credentials/deepseek-account-platform/src/protocol.ts': the configured
;;;; platform origin, the browser destinations Platform may send a user to, and the
;;;; deployment headers a request may carry.
;;;;
;;;; Differences from the original:
;;;;   URLs are parsed here
;;;;     The original uses the WHATWG `URL'.  This port parses the five parts it judges —
;;;;     scheme, user information, authority, path, query, fragment — which is exactly
;;;;     what the validators read.
;;;;   The reserved header set is data
;;;;     The original spells the list inline; here it is `+RESERVED-HEADER-NAMES+' so a
;;;;     deployment can see what it may not set.

(in-package #:eikonal.harness.credentials.deepseek-account-platform)

(define-condition platform-auth-error (error)
  ((code :initarg :code :reader platform-auth-error-code))
  (:report (lambda (condition stream)
             (format stream "account: ~a" (platform-auth-error-code condition)))))

(defstruct (url (:constructor %make-url (scheme authority user-info path query fragment)))
  "One parsed URL's parts, as the validators read them."
  (scheme "")
  (authority "")
  (user-info nil)
  (path "/")
  (query nil)
  (fragment nil))

(defun parse-url (value)
  "VALUE parsed into a URL, or NIL when it names no absolute URL."
  (when (stringp value)
    (let ((scheme-end (search "://" value)))
      (when scheme-end
        (let* ((scheme (string-downcase (subseq value 0 scheme-end)))
               (rest (subseq value (+ scheme-end 3)))
               (fragment-at (position #\# rest))
               (fragment (and fragment-at (subseq rest (1+ fragment-at))))
               (without-fragment (if fragment-at (subseq rest 0 fragment-at) rest))
               (query-at (position #\? without-fragment))
               (query (and query-at (subseq without-fragment (1+ query-at))))
               (without-query (if query-at (subseq without-fragment 0 query-at) without-fragment))
               (slash (position #\/ without-query))
               (authority (if slash (subseq without-query 0 slash) without-query))
               (path (if slash (subseq without-query slash) "/"))
               (at (position #\@ authority)))
          (when (plusp (length authority))
            ;; The authority is normalized the way a URL origin is: the host compares
            ;; case-insensitively, so it is stored lower case.
            (let* ((host-port (if at (subseq authority (1+ at)) authority))
                   (colon (position #\: host-port))
                   (host (if colon (subseq host-port 0 colon) host-port))
                   (port (and colon (subseq host-port colon))))
              (setf authority (concatenate 'string (string-downcase host) (or port ""))))
            (%make-url scheme
                       (if at (subseq authority (1+ at)) authority)
                       (and at (subseq authority 0 at))
                       (if (plusp (length path)) path "/")
                       query
                       fragment)))))))

(defun %url-origin (url)
  (format nil "~a://~a" (url-scheme url) (url-authority url)))

(defun %url-hostname (url)
  (let* ((authority (url-authority url))
         (colon (position #\: authority))
         (host (if colon (subseq authority 0 colon) authority)))
    (if (and (plusp (length host)) (char= (char host 0) #\[))
        host
        (string-downcase host))))

(defun %loopback-host-p (url)
  (member (%url-hostname url) '("localhost" "127.0.0.1" "[::1]") :test #'equal))

(defun platform-origin (value &key allow-loopback-http)
  "VALUE normalized as the platform origin.

An HTTPS origin is accepted; a loopback HTTP origin only when ALLOW-LOOPBACK-HTTP is
true, which is the development opt-in.  A path, query, fragment, or user information
is refused, because the origin is what every request is built on."
  (let ((url (parse-url value)))
    (unless url
      (error "account: platformOrigin must be an HTTPS origin or explicitly enabled loopback HTTP origin"))
    (unless (and (or (equal (url-scheme url) "https")
                     (and allow-loopback-http
                          (%loopback-host-p url)
                          (equal (url-scheme url) "http")))
                 (null (url-user-info url))
                 (equal (url-path url) "/")
                 (null (url-query url))
                 (null (url-fragment url)))
      (error "account: platformOrigin must be an HTTPS origin or explicitly enabled loopback HTTP origin"))
    (%url-origin url)))

(defun browser-url (value origin path &key rewrite-origin)
  "VALUE validated as a Platform-owned browser destination on ORIGIN at PATH.

Answers the URL to open.  A different origin (unless REWRITE-ORIGIN maps any HTTPS page),
a different path, user information, or a fragment is refused with `:protocol'."
  (let ((url (parse-url value)))
    (unless url
      (error 'platform-auth-error :code "protocol"))
    (let ((allowed (or (equal (%url-origin url) origin)
                       (and rewrite-origin (equal (url-scheme url) "https")))))
      (unless (and allowed
                   (equal (url-path url) path)
                   (null (url-user-info url))
                   (null (url-fragment url)))
        (error 'platform-auth-error :code "protocol")))
    (if rewrite-origin
        (format nil "~a~a~@[?~a~]" origin path (url-query url))
        (format nil "~a~a~@[?~a~]~@[#~a~]"
                (%url-origin url) (url-path url) (url-query url) (url-fragment url)))))

(alexandria:define-constant +reserved-header-names+ '("authorization" "x-dsh-auth-token" "host" "content-length"
    "transfer-encoding" "connection" "content-type")
  :test #'equalp
  :documentation "Header names a deployment may not set: the provider owns them.")

(defun platform-headers (values)
  "VALUES, an alist of header name to value, normalized and validated.

A reserved name, a duplicate (compared case-insensitively), or a name HTTP cannot
carry is refused."
  (let ((headers '())
        (names '()))
    (dolist (entry values)
      (let* ((name (car entry))
             (value (cdr entry))
             (key (string-downcase name)))
        (when (member key +reserved-header-names+ :test #'equal)
          (error "account: requestHeaders contains a reserved or duplicate header"))
        (when (member key names :test #'equal)
          (error "account: requestHeaders contains a reserved or duplicate header"))
        (unless (and (plusp (length key))
                     (every (lambda (character)
                              (or (alphanumericp character)
                                  (find character "-!#$%&'*+.^_`|~")))
                            key))
          (error "account: requestHeaders contains an invalid header"))
        (push key names)
        (push (cons key value) headers)))
    (nreverse headers)))
