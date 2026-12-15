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

;;; ---------------------------------------------------------------------------
;;; Address literals
;;; ---------------------------------------------------------------------------
;;; Upstream 0.2.1-rc.3 removed the resolver pre-check because a fake-IP proxy
;;; answers with addresses that are not public, and a pin would break it.  That
;;; reasoning is kept: this function reads the HOST AS SPELLED, without DNS, so a
;;; proxy deployment keeps working.  It still refuses the common SSRF literals --
;;; loopback, private, link-local, CGNAT, multicast, and the IPv6 equivalents --
;;; because those need no resolver to recognise.  The primary boundary remains
;;; the approval gate and the sandbox; this is the cheap half.

(defun %parse-ipv4 (text)
  "TEXT as four octets, or NIL when it is not a dotted-quad."
  (let ((parts (uiop:split-string text :separator ".")))
    (when (= (length parts) 4)
      (let ((octets (mapcar (lambda (part)
                              (when (and (plusp (length part))
                                         (every #'digit-char-p part))
                                (parse-integer part :junk-allowed nil)))
                            parts)))
        (when (and (every #'integerp octets)
                   (every (lambda (octet) (<= 0 octet 255)) octets))
          octets)))))

(defun %non-public-ipv4-p (octets)
  "Whether the four OCTETS name a non-public IPv4 destination."
  (destructuring-bind (a b c d) octets
    (declare (ignore d))
    (or (= a 0)                         ; 0.0.0.0/8
        (= a 10)                        ; 10/8
        (= a 127)                       ; loopback
        (and (= a 100) (<= 64 b 127))   ; 100.64/10 CGNAT
        (and (= a 169) (= b 254))       ; link-local
        (and (= a 172) (<= 16 b 31))    ; 172.16/12
        (and (= a 192) (= b 168))       ; 192.168/16
        (and (= a 192) (= b 0) (member c '(0 2)))       ; 192.0.0/24, 192.0.2/24
        (and (= a 198) (member b '(18 19)))             ; 198.18/15
        (and (= a 198) (= b 51) (= c 100))              ; 198.51.100/24
        (and (= a 203) (= b 0) (= c 113))               ; 203.0.113/24
        (>= a 224))))                   ; multicast and reserved

(defun %ipv6-groups (part)
  "PART's IPv6 groups as integers, `:invalid' when malformed, or NIL when empty."
  (if (string= part "")
      '()
      (let ((pieces (uiop:split-string part :separator ":"))
            (groups '()))
        (loop for piece in pieces
              for position from 0
              for last = (= position (1- (length pieces)))
              do (cond
                   ((zerop (length piece)) (return-from %ipv6-groups :invalid))
                   ((find #\. piece)
                    ;; A dotted IPv4 tail is legal only as the final piece.
                    (let ((ipv4 (and last (%parse-ipv4 piece))))
                      (unless ipv4 (return-from %ipv6-groups :invalid))
                      (push (+ (* (first ipv4) 256) (second ipv4)) groups)
                      (push (+ (* (third ipv4) 256) (fourth ipv4)) groups)))
                   ((or (> (length piece) 4)
                        (not (every (lambda (character) (digit-char-p character 16))
                                    piece)))
                    (return-from %ipv6-groups :invalid))
                   (t (push (parse-integer piece :radix 16) groups))))
        (nreverse groups))))

(defun %ipv6-octets (groups)
  "GROUPS (eight 16-bit values) as a 16-octet vector."
  (let ((out (make-array 16 :element-type '(unsigned-byte 8)))
        (index 0))
    (dolist (group groups out)
      (setf (aref out index) (ldb (byte 8 8) group)
            (aref out (1+ index)) (ldb (byte 8 0) group))
      (incf index 2))))

(defun %parse-ipv6 (text)
  "TEXT as a 16-octet vector, or NIL when it is not an IPv6 literal."
  (let* ((lower (string-downcase text))
         (zone (position #\% lower))
         (host (if zone (subseq lower 0 zone) lower))
         (double (search "::" host)))
    (cond
      ((null double)
       (let ((groups (%ipv6-groups host)))
         (when (and (listp groups) (= (length groups) 8))
           (%ipv6-octets groups))))
      (t
       (when (search "::" host :start2 (1+ double))
         (return-from %parse-ipv6 nil))
       (let ((left (%ipv6-groups (subseq host 0 double)))
             (right (%ipv6-groups (subseq host (+ double 2)))))
         (when (and (listp left) (listp right))
           (let ((missing (- 8 (length left) (length right))))
             (when (>= missing 1)
               (%ipv6-octets (append left
                                     (make-list missing :initial-element 0)
                                     right))))))))))

(defun %non-public-ipv6-octets-p (octets)
  "Whether the 16 OCTETS name a non-public IPv6 destination."
  (flet ((zero-range-p (start end)
           (loop for index from start below end
                 always (zerop (aref octets index)))))
    (let ((first (aref octets 0))
          (second (aref octets 1)))
      (cond
        ;; ::ffff:a.b.c.d and the deprecated ::a.b.c.d both carry an IPv4 half.
        ((and (zero-range-p 0 10)
              (= (aref octets 10) 255)
              (= (aref octets 11) 255))
         (%non-public-ipv4-p (list (aref octets 12) (aref octets 13)
                                   (aref octets 14) (aref octets 15))))
        ((zero-range-p 0 12)
         (%non-public-ipv4-p (list (aref octets 12) (aref octets 13)
                                   (aref octets 14) (aref octets 15))))
        ;; fc00::/7 unique local and ff00::/8 multicast are both first-nibble f;
        ;; fe80::/10 link-local is covered by the first byte's top bits.
        ((= (logand first #xfe) #xfc) t)
        ((and (= first #xfe) (= (logand second #xc0) #x80)) t)
        ((= first #xff) t)
        ;; 2001:db8::/32 documentation.
        ((and (= first #x20) (= second #x01)
              (= (aref octets 2) #x0d) (= (aref octets 3) #xb8)) t)
        (t nil)))))

(defun %non-public-ipv6-p (text)
  "Whether TEXT, an unbracketed IPv6 literal, is loopback/ULA/link-local/multicast.

The parsed octets decide when TEXT is a well-formed IPv6 spelling.  The older
textual heuristic remains as the fallback for a malformed colon spelling, so a
value this parser does not understand is not silently treated as public."
  (let* ((host (string-downcase text))
         (octets (%parse-ipv6 host)))
    (if octets
        (%non-public-ipv6-octets-p octets)
        (cond
          ((or (string= host "::") (string= host "::1")) t)
          ;; An IPv4-mapped address is classified by its IPv4 half.
          ((search "::ffff:" host)
           (let ((ipv4 (%parse-ipv4 (subseq host (+ (search "::ffff:" host) 7)))))
             (and ipv4 (%non-public-ipv4-p ipv4))))
          ((or (search "fe8" host) (search "fe9" host)
               (search "fea" host) (search "feb" host)) t) ; fe80::/10
          ((or (char= (char host 0) #\f) (char= (char host 0) #\F)) t) ; fc00::/7, ff00::/8
          ((search "2001:db8" host) t)
          (t nil)))))

(defun non-public-destination-p (hostname)
  "Whether HOSTNAME names a non-public destination as a literal.

Names are matched as written (`localhost' and the `.local' mDNS suffix are the
one exception); no DNS lookup is performed, so this cannot see a public name that
resolves to a private address.  That is the price of keeping a fake-IP proxy
working, and the reason the approval policy, not this predicate, is the boundary."
  (let ((host (string-downcase (or hostname ""))))
    (or (string= host "localhost")
        (and (>= (length host) 10)
             (string= ".localhost" (subseq host (- (length host) 10))))
        (and (>= (length host) 6)
             (string= ".local" (subseq host (- (length host) 6))))
        (let ((ipv4 (%parse-ipv4 host)))
          (and ipv4 (%non-public-ipv4-p ipv4)))
        (and (find #\: host) (%non-public-ipv6-p host)))))

(defun address-literal-p (hostname)
  "Whether HOSTNAME names an IPv4 or IPv6 literal rather than a DNS name."
  (let ((host (string-downcase (or hostname ""))))
    (and (plusp (length host))
         (or (not (null (%parse-ipv4 host)))
             (not (null (%parse-ipv6 host)))))))

(defun non-public-address-p (address)
  "Whether ADDRESS, a textual IPv4 or IPv6 literal, is non-public.

An address that is not a well-formed IP literal answers NIL here; callers that
obtained it from a resolver must refuse it separately rather than treat the NIL
as public.  The provider's resolver check does that."
  (let ((text (string-downcase (or address ""))))
    (cond
      ((find #\: text)
       (let ((octets (%parse-ipv6 text)))
         (and octets (%non-public-ipv6-octets-p octets))))
      (t
       (let ((ipv4 (%parse-ipv4 text)))
         (and ipv4 (%non-public-ipv4-p ipv4)))))))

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
