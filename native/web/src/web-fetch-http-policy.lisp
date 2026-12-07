;;;; policy.lisp --- the network-free URL and content-type policy
;;;;
;;;; Port of `packages/web/web-fetch-http/src/policy.ts'.  URL validation and
;;;; content-type classification: the pure half the provider composes with the
;;;; transport.  HTTP(S) only, no embedded credentials, a bounded length, and a
;;;; fetchable body kind.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The URL is parsed here, into a FETCH-URL structure
;;;;     The platform parses a URL and answers a `URL' object with `protocol',
;;;;     `hostname', `port', `username', `password', `pathname', and `href'.
;;;;     There is no URL library in this dependency set, so PARSE-FETCH-URL
;;;;     hand-parses the absolute form into a structure carrying those components.
;;;;     Only the components the port reads are modelled; the origin comparison
;;;;     `isSameOrigin' is not ported, because a redirect is never followed here
;;;;     (see PROVIDER.LISP), so no second URL is ever compared.
;;;;   A failure is the seam's WEB-ERROR, as upstream
;;;;     `new WebError(…, "WEB_INVALID_URL", { cause })' becomes
;;;;     `(error 'web-error …)'.  A parse failure with no underlying condition
;;;;     carries no cause, since the hand-written parser has no library error to
;;;;     chain.
;;;;   The charset decoder is a babel encoding designator
;;;;     `decoderForCharset' builds a platform `TextDecoder' whose `encoding' is
;;;;     what the test reads.  The transport hands over an already-decoded string,
;;;;     so there is no decoder object to build; CHARSET-ENCODING answers the
;;;;     `babel' encoding keyword the same label names, validating it against
;;;;     `babel:list-character-encodings'.  The WHATWG label canonicalization
;;;;     (`iso-8859-1' naming `windows-1252') is not reproduced: the label is
;;;;     matched to the same-named `babel' encoding, so the answer for
;;;;     `iso-8859-1' is `:iso-8859-1' rather than `windows-1252'.

(in-package #:eikonal.harness.native.web-fetch-http)

;;; ---------------------------------------------------------------------------
;;; The URL vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +web-fetch-max-url-length+ 2048
  :test #'equalp
  :documentation "Maximum accepted request URL length, in characters.")

(defstruct (fetch-url
            (:constructor %make-fetch-url
                (&key scheme hostname port username password path href)))
  "The components of a parsed absolute HTTP(S) URL."
  (scheme "" :read-only t)
  (hostname "" :read-only t)
  (port nil :read-only t)
  (username nil :read-only t)
  (password nil :read-only t)
  (path "" :read-only t)
  (href "" :read-only t))

(defun %scheme-char-p (character)
  "Whether CHARACTER may appear in a URL scheme."
  (or (alpha-char-p character)
      (digit-char-p character)
      (find character "+-.")))

(defun %parse-host-port (text)
  "TEXT as (values hostname port), or (values NIL NIL) when malformed.

An IPv6 literal is bracketed; anything after the closing bracket is the port."
  (if (and (plusp (length text)) (char= (char text 0) #\[))
      (let ((close (position #\] text)))
        (when (or (null close) (= close 1))
          (return-from %parse-host-port (values nil nil)))
        (let ((hostname (subseq text 1 close))
              (rest (subseq text (1+ close))))
          (cond ((string= rest "") (values hostname nil))
                ((char= (char rest 0) #\:)
                 (values hostname (subseq rest 1)))
                (t (values nil nil)))))
      (let ((colon (position #\: text :from-end t)))
        (cond ((null colon) (values text nil))
              ((zerop colon) (values nil nil))
              (t (values (subseq text 0 colon) (subseq text (1+ colon))))))))

(defun %parse-fetch-url (input)
  "INPUT as a FETCH-URL, or NIL when it is not an absolute URL."
  (let ((colon (position #\: input)))
    (when (or (null colon) (zerop colon))
      (return-from %parse-fetch-url nil))
    (let ((scheme (string-downcase (subseq input 0 colon))))
      (unless (every #'%scheme-char-p scheme)
        (return-from %parse-fetch-url nil))
      (let ((rest (subseq input (1+ colon))))
        (unless (and (>= (length rest) 2) (string= "//" (subseq rest 0 2)))
          (return-from %parse-fetch-url nil))
        (let* ((after (subseq rest 2))
               (end (or (position-if (lambda (character) (find character "/?#"))
                                     after)
                        (length after)))
               (authority (subseq after 0 end))
               (tail (subseq after end))
               (at (position #\@ authority :from-end t))
               (userinfo (and at (subseq authority 0 at)))
               (hostport (if at (subseq authority (1+ at)) authority)))
          (multiple-value-bind (hostname port) (%parse-host-port hostport)
            (when (or (null hostname) (string= hostname ""))
              (return-from %parse-fetch-url nil))
            (let ((user nil) (password nil))
              (when userinfo
                (let ((user-colon (position #\: userinfo)))
                  (if user-colon
                      (setf user (subseq userinfo 0 user-colon)
                            password (subseq userinfo (1+ user-colon)))
                      (setf user userinfo))))
              (%make-fetch-url
               :scheme scheme
               :hostname (string-downcase hostname)
               :port (and port (plusp (length port)) port)
               :username (and user (plusp (length user)) user)
               :password (and password (plusp (length password)) password)
               :path (if (string= tail "") "/" tail)
               :href input))))))))

(defun parse-fetch-url (input)
  "Parse INPUT and enforce the network-independent transport restrictions:
HTTP(S) only and no embedded credentials.

Signals WEB-ERROR `WEB_INVALID_URL' when INPUT is not an absolute HTTP(S) URL,
and `WEB_BLOCKED_URL' when it carries credentials."
  (let ((url (%parse-fetch-url input)))
    (unless url
      (error 'web-error
             :message (format nil "invalid URL: ~a" input)
             :code "WEB_INVALID_URL"))
    (unless (member (fetch-url-scheme url) '("http" "https") :test #'string=)
      (error 'web-error
             :message (format nil "unsupported URL scheme \"~a\" (only http and https are allowed)"
                              (fetch-url-scheme url))
             :code "WEB_INVALID_URL"))
    (when (or (fetch-url-username url) (fetch-url-password url))
      (error 'web-error
             :message "credentials in URLs are not allowed"
             :code "WEB_BLOCKED_URL"))
    url))

(defun validate-fetch-url (input)
  "Validate INPUT against the complete pre-network policy: bounded length plus
the restrictions PARSE-FETCH-URL enforces."
  (when (> (length input) +web-fetch-max-url-length+)
    (error 'web-error
           :message (format nil "URL exceeds the maximum length of ~d" +web-fetch-max-url-length+)
           :code "WEB_INVALID_URL"))
  (parse-fetch-url input))

;;; ---------------------------------------------------------------------------
;;; Content-type classification
;;; ---------------------------------------------------------------------------

(defun %before-semicolon (text)
  "TEXT up to its first semicolon, trimmed and lower-cased."
  (let* ((semicolon (position #\; text))
         (head (if semicolon (subseq text 0 semicolon) text)))
    (string-downcase (string-trim '(#\space #\tab) head))))

(defun %ends-with (text suffix)
  "Whether TEXT ends with SUFFIX."
  (let ((offset (- (length text) (length suffix))))
    (and (not (minusp offset)) (string= text suffix :start1 offset))))

(defun classify-content-type (content-type)
  "Classify a response CONTENT-TYPE into a decodable body kind.

`text/html' and `application/xhtml+xml' are :HTML; other `text/*' plus a few
structured text types are :TEXT; anything else — including NIL, a response with
no `Content-Type' at all — is NIL."
  (let ((mime (%before-semicolon (or content-type ""))))
    (cond ((member mime '("text/html" "application/xhtml+xml") :test #'string=) :html)
          ((and (>= (length mime) 5) (string= "text/" (subseq mime 0 5))) :text)
          ((member mime '("application/json" "application/xml") :test #'string=) :text)
          ((or (%ends-with mime "+json") (%ends-with mime "+xml")) :text)
          (t nil))))

(defun parse-charset (content-type)
  "The `charset' parameter of CONTENT-TYPE, lower-cased, or NIL when absent."
  (let* ((text (or content-type ""))
         (position (search "charset" (string-downcase text))))
    (when (and position (search ";" text :end2 position))
      (let ((equals (position #\= text :start (min (length text) (+ position 7)))))
        (when equals
          (let* ((start (1+ equals))
                 (start (if (and (< start (length text)) (char= (char text start) #\"))
                            (1+ start)
                            start))
                 (end (or (position-if (lambda (character)
                                         (or (char= character #\") (char= character #\;)))
                                       text :start start)
                          (length text)))
                 (label (string-trim '(#\space #\tab) (subseq text start end))))
            (when (plusp (length label))
              (string-downcase label))))))))

(defun charset-encoding (charset)
  "The `babel' encoding CHARSET names, defaulting to UTF-8 when it is NIL.

Signals WEB-ERROR `WEB_UNSUPPORTED_CONTENT_TYPE' for a label no encoding has,
rather than falling back — a wrong guess would return mojibake."
  (if (null charset)
      :utf-8
      (or (find charset (list-character-encodings)
                :key (lambda (encoding) (string-downcase (symbol-name encoding)))
                :test #'string=)
          (error 'web-error
                 :message (format nil "unsupported charset \"~a\"" charset)
                 :code "WEB_UNSUPPORTED_CONTENT_TYPE"))))
