;;;; network.lisp --- the public-address policy
;;;;
;;;; Port of `packages/web/web-fetch-http/src/network.ts'.  One DNS answer set is
;;;; validated before any connection is opened, so a hostname that resolves to a
;;;; private, loopback, or otherwise non-public destination is refused.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The IPv4 and IPv6 parsers and range tests are written here
;;;;     `ipaddr.js' answers `parse' and `range' over a textual address, and
;;;;     `node:net' answers `isIP'.  This port hand-writes both: an address is
;;;;     read into its octets, and the octets are classified against the ranges
;;;;     the original left to the library.  The IPv6 formatter is uncompressed
;;;;     (eight groups, no `::'), which reparses to the same bytes.
;;;;   The DNS lookup is a seam, and its answer set is not pinned
;;;;     `systemLookup' from `node:dns/promises' becomes SYSTEM-RESOLVER, which
;;;;     answers the `gethostbyname' set through SB-BSD-SOCKETS.  The pinned
;;;;     transport (`requestPinned', `requestVia', `publicHttpNetwork', and the
;;;;     `createPinnedLookup' connector) has no counterpart: there is no
;;;;     dispatcher to pin a connection through, and the transport is instead the
;;;;     provider's `:fetch' option, whose own HTTP client resolves the hostname
;;;;     when it connects.  The address validation here is therefore a pre-check:
;;;;     the answer set the transport later connects to is the transport's to
;;;;     decide, and a DNS rebinding between the two resolutions is not prevented
;;;;     the way the pinned agent prevented it.  A host that must keep that
;;;;     guarantee supplies a transport that pins.
;;;;   Cancellation is observed at checkpoints
;;;;     `raceWithSignal' races a pending OS lookup against an `AbortSignal'.  A
;;;;     synchronous resolver cannot be interrupted, so the signal is checked
;;;;     before the resolver runs and again after it answers.  A pre-aborted
;;;;     signal and a resolver that aborts synchronously are both seen; an abort
;;;;     that lands while a blocking lookup is in the OS is not, because there is
;;;;     no thread to cancel it from.
;;;;   The address set is `public-address' structures
;;;;     The original's `{ address, family }' literals become
;;;;     PUBLIC-ADDRESS structures with read-only accessors, so a resolver's
;;;;     answer cannot be confused with any other two-element value.

(in-package #:dsh.web.web-fetch-http)

;;; ---------------------------------------------------------------------------
;;; The address vocabulary
;;; ---------------------------------------------------------------------------

(defstruct (public-address
            (:constructor make-public-address (&key address family)))
  "One resolved address retained for the transport."
  (address "" :read-only t)
  (family 4 :read-only t))

;;; ---------------------------------------------------------------------------
;;; Reading an IP literal
;;; ---------------------------------------------------------------------------

(defun %split-char (text character)
  "TEXT split on CHARACTER, as a list of substrings."
  (let ((parts '()) (start 0))
    (loop for index from 0 below (length text)
          when (char= (char text index) character)
            do (push (subseq text start index) parts)
               (setf start (1+ index)))
    (push (subseq text start) parts)
    (nreverse parts)))

(defun %parse-ipv4 (text)
  "TEXT as four octets, or NIL when it is not an IPv4 literal."
  (let ((parts (%split-char text #\.)))
    (when (= 4 (length parts))
      (let ((octets
              (loop for part in parts
                    for value = (and (plusp (length part))
                                     (<= (length part) 3)
                                     (every #'digit-char-p part)
                                     (parse-integer part))
                    collect (and value (<= value 255) value))))
        (when (every #'integerp octets)
          (coerce octets 'vector))))))

(defun %parse-ipv6-groups (text)
  "TEXT as a list of 16-bit words, or the keyword :INVALID when it is malformed.

The empty string is the valid empty group list, which is what `::' still needs."
  (if (string= text "")
      '()
      (let ((parts (%split-char text #\:)))
        (if (every (lambda (part)
                     (and (plusp (length part))
                          (<= (length part) 4)
                          (every (lambda (character) (digit-char-p character 16)) part)))
                   parts)
            (mapcar (lambda (part) (parse-integer part :radix 16)) parts)
            :invalid))))

(defun %words->bytes (words)
  "The eight 16-bit WORDS as a 16-octet vector."
  (let ((bytes (make-array 16 :element-type '(unsigned-byte 8))))
    (loop for word in words
          for index from 0 by 2
          do (setf (aref bytes index) (ldb (byte 8 8) word)
                   (aref bytes (1+ index)) (ldb (byte 8 0) word)))
    bytes))

(defun %parse-ipv6 (text)
  "TEXT as sixteen octets, or NIL when it is not an IPv6 literal."
  (when (or (find #\% text) (string= text ""))
    (return-from %parse-ipv6 nil))
  (let ((core text)
        (v4-words '()))
    (when (find #\. core)
      (let ((colon (position #\: core :from-end t)))
        (when (null colon)
          (return-from %parse-ipv6 nil))
        (let ((v4 (%parse-ipv4 (subseq core (1+ colon)))))
          (when (null v4)
            (return-from %parse-ipv6 nil))
          (setf v4-words (list (logior (ash (aref v4 0) 8) (aref v4 1))
                               (logior (ash (aref v4 2) 8) (aref v4 3)))
                core (subseq core 0 colon)))))
    (let ((double (search "::" core)))
      (if double
          (let ((left (%parse-ipv6-groups (subseq core 0 double)))
                (right (%parse-ipv6-groups (subseq core (+ double 2)))))
            (when (or (eq left :invalid) (eq right :invalid))
              (return-from %parse-ipv6 nil))
            (let ((fill (- 8 (length left) (length right) (length v4-words))))
              (when (minusp fill)
                (return-from %parse-ipv6 nil))
              (%words->bytes (append left (make-list fill :initial-element 0)
                                     right v4-words))))
          (let ((groups (%parse-ipv6-groups core)))
            (when (eq groups :invalid)
              (return-from %parse-ipv6 nil))
            (let ((words (append groups v4-words)))
              (when (/= 8 (length words))
                (return-from %parse-ipv6 nil))
              (%words->bytes words)))))))

(defun %parse-ip (text)
  "TEXT as (values octets family), with FAMILY 4 or 6, or (values NIL NIL)."
  (let ((v4 (%parse-ipv4 text)))
    (if v4
        (values v4 4)
        (let ((v6 (%parse-ipv6 text)))
          (if v6
              (values v6 6)
              (values nil nil))))))

(defun %format-ipv4 (octets)
  "OCTETS as a dotted-quad string."
  (format nil "~d.~d.~d.~d" (aref octets 0) (aref octets 1)
          (aref octets 2) (aref octets 3)))

(defun %format-ipv6 (bytes)
  "BYTES as an eight-group IPv6 string, uncompressed."
  (format nil "~{~x~^:~}"
          (loop for index from 0 below 16 by 2
                collect (logior (ash (aref bytes index) 8) (aref bytes (1+ index))))))

;;; ---------------------------------------------------------------------------
;;; Classifying an address
;;; ---------------------------------------------------------------------------

(defun %ipv4-range (octets)
  "The range of the four-octet vector OCTETS, as a keyword."
  (let ((a (aref octets 0)) (b (aref octets 1)) (c (aref octets 2)) (d (aref octets 3)))
    (cond ((and (zerop a) (zerop b) (zerop c) (zerop d)) :unspecified)
          ((zerop a) :reserved)
          ((= a 10) :private)
          ((and (= a 100) (<= 64 b 127)) :carrier-grade-nat)
          ((= a 127) :loopback)
          ((and (= a 169) (= b 254)) :link-local)
          ((and (= a 172) (<= 16 b 31)) :private)
          ((and (= a 192) (= b 0) (= c 0)) :reserved)
          ((and (= a 192) (= b 0) (= c 2)) :reserved)
          ((and (= a 192) (= b 88) (= c 99)) :reserved)
          ((and (= a 192) (= b 168)) :private)
          ((and (= a 198) (<= 18 b 19)) :reserved)
          ((and (= a 198) (= b 51) (= c 100)) :reserved)
          ((and (= a 203) (= b 0) (= c 113)) :reserved)
          ((<= 224 a 239) :multicast)
          ((>= a 240) :reserved)
          (t :unicast))))

(defun %ipv4-mapped-p (bytes)
  "Whether the sixteen-octet BYTES are an IPv4-mapped address (::ffff:0:0/96)."
  (and (loop for index from 0 below 10 always (zerop (aref bytes index)))
       (= (aref bytes 10) 255)
       (= (aref bytes 11) 255)))

(defun %ipv6-range (bytes)
  "The range of the sixteen-octet BYTES, as a keyword."
  (cond ((loop for index from 0 below 16 always (zerop (aref bytes index))) :unspecified)
        ((and (loop for index from 0 below 15 always (zerop (aref bytes index)))
              (= (aref bytes 15) 1)) :loopback)
        ((= (logand (aref bytes 0) #xfe) #xfc) :unique-local)
        ((and (= (aref bytes 0) #xfe) (= (logand (aref bytes 1) #xc0) #x80)) :link-local)
        ((= (aref bytes 0) #xff) :multicast)
        ((%ipv4-mapped-p bytes) :ipv4-mapped)
        ((and (= (aref bytes 0) #x00) (= (aref bytes 1) #x64)
              (= (aref bytes 2) #xff) (= (aref bytes 3) #x9b)) :rfc6052)
        ((= (aref bytes 0) #x20)
         (cond ((= (aref bytes 1) #x02) :6to4)
               ((and (zerop (aref bytes 1)) (zerop (aref bytes 2)) (zerop (aref bytes 3))) :teredo)
               ((and (= (aref bytes 1) #x0d) (= (aref bytes 2) #xb8)) :reserved)
               (t :unicast)))
        (t :unicast)))

(defun is-public-ip-address (input)
  "Whether INPUT is a globally reachable unicast address.

IPv4-mapped IPv6 is classified by its embedded IPv4 address; transition and
translation prefixes are not unicast, so a NAT64 address is not public here."
  (multiple-value-bind (bytes family) (%parse-ip input)
    (cond ((null bytes) nil)
          ((= family 4) (eq :unicast (%ipv4-range bytes)))
          ((%ipv4-mapped-p bytes) (eq :unicast (%ipv4-range (subseq bytes 12 16))))
          (t (eq :unicast (%ipv6-range bytes))))))

(defun %strip-ipv6-brackets (hostname)
  "HOSTNAME without the brackets a WHATWG URL retains around an IPv6 literal."
  (if (and (plusp (length hostname))
           (char= (char hostname 0) #\[)
           (char= (char hostname (1- (length hostname))) #\]))
      (subseq hostname 1 (1- (length hostname)))
      hostname))

(defun is-non-public-ip-literal (hostname)
  "Whether HOSTNAME is an IP literal that RESOLVE-PUBLIC-ADDRESSES would refuse."
  (let ((unbracketed (%strip-ipv6-brackets hostname)))
    (and (nth-value 1 (%parse-ip unbracketed))
         (not (is-public-ip-address unbracketed)))))

;;; ---------------------------------------------------------------------------
;;; NAT64
;;; ---------------------------------------------------------------------------

(defparameter +rfc6052-prefix-lengths+ '(32 40 48 56 64 96)
  "RFC 6052 prefix lengths that may carry an IPv4 destination through NAT64.")

(defparameter +ipv4only-discovery-host+ "ipv4only.arpa"
  "RFC 7050's reserved hostname, used to discover the DNS64 prefix set.")

(defparameter +ipv4only-sentinels+ '("192.0.0.170" "192.0.0.171")
  "The IPv4 addresses RFC 7050 reserves to signal a DNS64 prefix.")

(defun %concat-dotted (octets)
  "OCTETS as a dotted-quad string, when it holds exactly four of them."
  (when (= 4 (length octets))
    (format nil "~{~d~^.~}" octets)))

(defun %embedded-ipv4 (bytes length)
  "The IPv4 address embedded in BYTES at the RFC 6052 prefix LENGTH, or NIL."
  (cond ((= length 96) (%concat-dotted (coerce (subseq bytes 12 16) 'list)))
        ((not (zerop (aref bytes 8))) nil)
        (t (let* ((prefix-octets (/ length 8))
                  (before (- 8 prefix-octets))
                  (octets (append
                           (loop for index from prefix-octets
                                 below (+ prefix-octets before)
                                 collect (aref bytes index))
                           (loop for index from 9
                                 below (+ 9 (- 4 before))
                                 collect (aref bytes index)))))
             (%concat-dotted octets)))))

(defun %translated-ipv4 (input prefixes)
  "The IPv4 address INPUT translates to through one of PREFIXES, or NIL.

PREFIXES are plists of `:bytes' and `:length' discovered by
DISCOVER-NAT64-PREFIXES."
  (multiple-value-bind (bytes family) (%parse-ip input)
    (when (and bytes (= family 6))
      (dolist (prefix prefixes)
        (let ((prefix-bytes (getf prefix :bytes))
              (length (getf prefix :length)))
          (when (loop for index from 0 below (/ length 8)
                      always (= (aref bytes index) (aref prefix-bytes index)))
            (let ((embedded (%embedded-ipv4 bytes length)))
              (when embedded
                (return-from %translated-ipv4 embedded)))))))))

(defun %resolve-with-signal (resolver hostname signal)
  "Call RESOLVER for HOSTNAME, observing SIGNAL at the two checkpoints.

A pre-aborted signal never reaches the resolver; a resolver that aborts the
caller synchronously is seen on the way back.  A lookup already inside the OS
cannot be interrupted, which is the synchronous port's one lost race."
  (when (and signal (abort-signal-aborted-p signal))
    (error 'web-error
           :message "web fetch aborted during hostname resolution"
           :code "WEB_ABORTED"
           :cause (abort-signal-reason signal)))
  (let ((answer (funcall resolver hostname signal)))
    (when (and signal (abort-signal-aborted-p signal))
      (error 'web-error
             :message "web fetch aborted during hostname resolution"
             :code "WEB_ABORTED"
             :cause (abort-signal-reason signal)))
    answer))

(defun %discover-nat64-prefixes (signal resolver)
  "Discover the active DNS64 prefix set through the reserved hostname."
  (let ((discovered (%resolve-with-signal resolver +ipv4only-discovery-host+ signal))
        (prefixes '())
        (seen (make-hash-table :test #'equal)))
    (dolist (entry discovered)
      (let ((bytes (and (= 6 (public-address-family entry))
                        (%parse-ipv6 (public-address-address entry)))))
        (when bytes
          (dolist (length +rfc6052-prefix-lengths+)
            (let ((embedded (%embedded-ipv4 bytes length)))
              (when (and embedded (member embedded +ipv4only-sentinels+ :test #'string=))
                (let* ((prefix-bytes (subseq bytes 0 (/ length 8)))
                       (key (format nil "~d:~{~d~^.~}" length (coerce prefix-bytes 'list))))
                  (unless (gethash key seen)
                    (setf (gethash key seen) t)
                    (push (list :bytes prefix-bytes :length length) prefixes)))))))))
    (nreverse prefixes)))

;;; ---------------------------------------------------------------------------
;;; Resolving a hostname
;;; ---------------------------------------------------------------------------

(defun resolve-public-addresses (hostname signal &optional (resolver #'system-resolver))
  "Resolve HOSTNAME once and refuse the whole answer set if any destination is
not public.  The returned addresses are the only ones a consumer may trust.

An IP literal needs no resolution; a name is looked up through RESOLVER.  A NAT64
address whose embedded IPv4 destination is non-public is refused too."
  (let* ((unbracketed (%strip-ipv6-brackets hostname))
         (literal (%parse-ip unbracketed)))
    (let ((resolved (if literal
                        (list (make-public-address
                               :address unbracketed
                               :family (nth-value 1 (%parse-ip unbracketed))))
                        (%resolve-with-signal resolver unbracketed signal))))
      (when (null resolved)
        (error 'web-error
               :message (format nil "hostname ~s resolved to no addresses" hostname)
               :code "WEB_PROVIDER_ERROR"))
      (let* ((has-ipv6 (some (lambda (entry)
                               (and (= 6 (public-address-family entry))
                                    (= 6 (nth-value 1 (%parse-ip (public-address-address entry))))))
                             resolved))
             (prefixes (if has-ipv6 (%discover-nat64-prefixes signal resolver) '())))
        (loop for entry in resolved
              collect
              (let ((address (public-address-address entry))
                    (family (public-address-family entry)))
                (unless (and (member family '(4 6))
                             (eql family (nth-value 1 (%parse-ip address))))
                  (error 'web-error
                         :message (format nil "hostname ~s resolved to an invalid IP address" hostname)
                         :code "WEB_PROVIDER_ERROR"))
                (unless (is-public-ip-address address)
                  (error 'web-error
                         :message (format nil "URL hostname ~s resolves to a non-public IP address" hostname)
                         :code "WEB_BLOCKED_URL"))
                (let ((translated (%translated-ipv4 address prefixes)))
                  (when (and translated (not (is-public-ip-address translated)))
                    (error 'web-error
                           :message (format nil
                                            "URL hostname ~s resolves through NAT64 to a non-public IPv4 address"
                                            hostname)
                           :code "WEB_BLOCKED_URL")))
                entry))))))

(defun system-resolver (hostname signal)
  "Resolve HOSTNAME through the platform's `gethostbyname' answer set.

The default DNS seam, standing in for `node:dns/promises'.  It answers the A
record set the platform returns, which in practice is IPv4; a host that needs
AAAA coverage or the full validated set supplies its own `:resolve-addresses'."
  (declare (ignore signal))
  (handler-case
      (let ((entry (sb-bsd-sockets:get-host-by-name hostname)))
        (loop for address in (sb-bsd-sockets:host-ent-addresses entry)
              collect (make-public-address
                       :address (if (= 4 (length address))
                                    (%format-ipv4 address)
                                    (%format-ipv6 address))
                       :family (if (= 4 (length address)) 4 6))))
    (error (condition)
      (error 'web-error
             :message (format nil "hostname ~s could not be resolved: ~a" hostname condition)
             :code "WEB_PROVIDER_ERROR"
             :cause condition))))