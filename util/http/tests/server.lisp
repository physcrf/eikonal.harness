;;;; server.lisp --- a mock HTTP server for the transport tests
;;;;
;;;; The transport's job is to turn a socket into the seam's plists, so a test
;;;; of it needs a socket that answers known bytes.  This is a one-connection
;;;; (or n-connection) HTTP/1.1 server: it reads a request line, headers and a
;;;; body, records them, and writes back whatever the test's responder says.
;;;; It answers one connection at a time on a thread, because the client — the
;;;; transport itself — blocks until the reply arrives.
;;;;
;;;; A test reads what was received from MOCK-SERVER-REQUESTS, newest first, so
;;;; it can assert on the bytes the transport actually put on the wire rather
;;;; than only on the response it built.  Anything the server fails at lands in
;;;; MOCK-SERVER-ERRORS, and a test asserts that list is empty: a swallowed
;;;; failure here would look like a transport that answered nothing, which is
;;;; the wrong lesson to learn from a broken test.

(in-package #:eikonal.harness.util.http/tests)

(defstruct (mock-server (:constructor %make-mock-server))
  "A listener, its thread, and what it has received."
  socket
  thread
  url
  respond
  (requests '())
  (errors '())
  stopping
  ;; A responder that answered `connection: keep-alive' may have its connection kept
  ;; open instead of closed here, so a case can see whether the client pooled it.
  linger
  (lingering '()))

(defun read-line-octets (stream)
  "One line of STREAM as octets, without its terminator, or NIL at end of file.

The stream is binary — the point of this server is to see the bytes the
transport sent — so a line is read by hand.  The terminator is a line feed, and
a carriage return before it is part of the terminator rather than of the line."
  (let ((octets (make-array 16
                            :element-type '(unsigned-byte 8)
                            :adjustable t
                            :fill-pointer 0)))
    (block read
      (loop
        (let ((octet (read-byte stream nil nil)))
          (when (null octet) (return-from read nil))
          (when (= octet 10)
            (when (and (plusp (fill-pointer octets))
                       (= 13 (aref octets (1- (fill-pointer octets)))))
              (decf (fill-pointer octets)))
            (return-from read (subseq octets 0 (fill-pointer octets))))
          (vector-push-extend octet octets))))))

(defun octets-as-text (octets)
  "OCTETS as UTF-8 text, or the empty string for NIL."
  (if octets
      (babel:octets-to-string octets :encoding :utf-8 :errorp nil)
      ""))

(defun read-request (stream)
  "Answer four values: the request's method, target, headers, and body octets.

The request line is split on spaces and the headers on the first colon, which is
the whole of what this server needs to know about the protocol."
  (let* ((line (octets-as-text (read-line-octets stream)))
         (parts (uiop:split-string line :separator " "))
         (headers (loop for header = (octets-as-text (read-line-octets stream))
                        until (or (null header) (zerop (length header)))
                        collect (let ((colon (position #\: header)))
                                  (cons (subseq header 0 colon)
                                        (string-left-trim " "
                                                          (subseq header (1+ colon)))))))
         (length (let ((found (cdr (assoc "content-length" headers
                                          :test #'string-equal))))
                   (if found (parse-integer found) 0)))
         (body (make-array length :element-type '(unsigned-byte 8))))
    (read-sequence body stream)
    (values (first parts) (second parts) headers body)))

(defun reason-phrase (status)
  "The reason phrase this server writes for STATUS."
  (case status
    (200 "OK")
    (302 "Found")
    (400 "Bad Request")
    (429 "Too Many Requests")
    (500 "Internal Server Error")
    (otherwise "Status")))

(defun %piece-octets (piece)
  "PIECE as octets: text is encoded as UTF-8, octets are answered as they stand."
  (if (stringp piece)
      (babel:string-to-octets piece :encoding :utf-8)
      piece))

(defun %response-pieces (body)
  "BODY as the pieces one response writes, in order.

A body that is text or octets is one piece, which is the ordinary answer; a LIST
is a sequence of pieces, and a piece that is `(:sleep SECONDS)' waits instead of writing.  An answer written over time is what the transport's incremental read and
its idle bound are about, and one `write-sequence' cannot express either."
  (if (listp body) body (list body)))

(defun %piece-length (piece)
  "How many octets PIECE contributes to the body."
  (if (and (consp piece) (eq (car piece) :sleep))
      0
      (length (%piece-octets piece))))

(defun %response-header (headers name)
  "The value of NAME in HEADERS, or NIL."
  (cdr (assoc name headers :test #'string-equal)))

(defun response-chunked-p (headers)
  "Whether the responder asked for a chunked reply."
  (let ((value (%response-header headers "transfer-encoding")))
    (and value (string-equal value "chunked"))))

(defun write-response (stream status headers body)
  "Write one response to STREAM.

BODY is text or octets for an answer written at once, or a list of pieces for an
answer written over time (see `%RESPONSE-PIECES').  The length is written here
rather than by a test so that no test can disagree with the bytes it sends.

The responder chooses the framing through two of its headers.  A
`transfer-encoding: chunked' header writes the body as one chunk per piece, which
is what a provider streaming server-sent events sends and what makes the library
wrap the body it hands back.  A `connection' header is written as given, so a test
can ask for a kept-alive reply; without one the connection is closed, which keeps
this server free of the keep-alive state a pooled connection would need."
  (let* ((pieces (%response-pieces body))
         (chunked (response-chunked-p headers))
         (length (loop for piece in pieces sum (%piece-length piece)))
         (head (with-output-to-string (out)
                 (format out "HTTP/1.1 ~d ~a~C~C"
                         status (reason-phrase status) #\Return #\Newline)
                 (dolist (header headers)
                   ;; The framing and connection headers are this server's to
                   ;; write, so a responder's spelling of one cannot contradict
                   ;; the bytes below.
                   (unless (member (car header)
                                   '("content-length" "transfer-encoding" "connection")
                                   :test #'string-equal)
                     (format out "~a: ~a~C~C"
                             (car header) (cdr header) #\Return #\Newline)))
                 (if chunked
                     (format out "transfer-encoding: chunked~C~C" #\Return #\Newline)
                     (format out "content-length: ~d~C~C" length #\Return #\Newline))
                 (format out "connection: ~a~C~C"
                         (or (%response-header headers "connection") "close")
                         #\Return #\Newline)
                 (format out "~C~C" #\Return #\Newline))))
    (write-sequence (babel:string-to-octets head :encoding :utf-8) stream)
    (dolist (piece pieces)
      (if (and (consp piece) (eq (car piece) :sleep))
          ;; Flushed before the wait, so the pieces around it really are separate
          ;; reads on the client's side and the wait really is silence.
          (progn (finish-output stream) (sleep (second piece)))
          (let ((octets (%piece-octets piece)))
            (when chunked
              (write-sequence
               (babel:string-to-octets (format nil "~x~C~C" (length octets)
                                               #\Return #\Newline)
                                       :encoding :utf-8)
               stream))
            (write-sequence octets stream)
            (when chunked
              (write-sequence (babel:string-to-octets (format nil "~C~C" #\Return #\Newline)
                                                      :encoding :utf-8)
                              stream))
            (finish-output stream))))
    (when chunked
      (write-sequence
       (babel:string-to-octets (format nil "0~C~C~C~C"
                                       #\Return #\Newline #\Return #\Newline)
                               :encoding :utf-8)
       stream))
    (finish-output stream)))

(defun close-mock-listener (server)
  "Close SERVER's listener, tolerating one that is already closed."
  (handler-case (usocket:socket-close (mock-server-socket server))
    (error () nil)))

(defun serve-connection (server)
  "Answer one connection on SERVER, recording what was received."
  (let ((connection (usocket:socket-accept (mock-server-socket server)))
        (keep-open nil))
    (unwind-protect
         (handler-case
             (multiple-value-bind (method target headers body)
                 (read-request (usocket:socket-stream connection))
               (push (list :method method :target target
                           :headers headers :body body)
                     (mock-server-requests server))
               (multiple-value-bind (status response-headers response-body)
                   (funcall (mock-server-respond server) method target headers body)
                 (write-response (usocket:socket-stream connection)
                                 status response-headers response-body)
                 (setf keep-open
                       (and (mock-server-linger server)
                            (let ((value (%response-header response-headers "connection")))
                              (and value (string-equal value "keep-alive")))))))
           (error (condition)
             (push condition (mock-server-errors server))))
      (if keep-open
          (push connection (mock-server-lingering server))
          (usocket:socket-close connection)))))

(defun serve-connections (server count)
  "Answer COUNT connections on SERVER's listener, one at a time, then close it.

The listener is closed here, once the promised connections are answered, so that
a request the test did not expect — a transport that followed a redirect, say —
is refused at once instead of being queued behind a listener nobody is accepting
on, where the client would wait out its read timeout before failing."
  (handler-case
      (loop repeat count
            do (serve-connection server))
    (error (condition)
      ;; The listener closing under a pending accept is how this server stops,
      ;; so that failure is expected.  Any other is the test's to see.
      (unless (mock-server-stopping server)
        (push condition (mock-server-errors server)))))
  (close-mock-listener server))

(defun start-mock-server (respond &key (connections 1) linger)
  "Start a mock server answering CONNECTIONS requests through RESPOND.

RESPOND takes the method, target, headers and body of a request and answers
three values: a status, an alist of response headers, and a body that is text or
octets.  The server is on 127.0.0.1 at a port the system picks, and the thread
serves one connection at a time and then exits on its own."
  (let* ((socket (usocket:socket-listen "127.0.0.1" 0
                                        :reuse-address t
                                        ;; The library's default is a character
                                        ;; stream, and this server reads the
                                        ;; request a byte at a time so that a
                                        ;; body arrives as the octets it was.
                                        :element-type '(unsigned-byte 8)))
         (server (%make-mock-server
                  :socket socket
                  :respond respond
                  :linger linger
                  :url (format nil "http://127.0.0.1:~d"
                               (usocket:get-local-port socket)))))
    (setf (mock-server-thread server)
          (bordeaux-threads:make-thread
           (lambda () (serve-connections server connections))
           :name "eikonal.harness.util.http mock server"))
    server))

(defun mock-server-authority (server)
  "The pool key dexador would file this server's connections under.

The URL is that key: the library files a connection under scheme and authority, and
the listener is closed once its promised connections are served, so its port cannot be
asked for afterwards."
  (mock-server-url server))

(defun pool-size (authority)
  "How many connections dexador's pool holds for AUTHORITY."
  (let ((pool dexador:*connection-pool*))
    (if (null pool)
        0
        (length (gethash authority
                         (dexador.connection-cache::lru-pool-hash-table pool))))))

(defun stop-mock-server (server)
  "Stop SERVER and answer how many requests it received.

The listener is closed, and the serving thread has already closed it itself once
it answered the promised connections, so the wait below is normally over before
it starts.  It is bounded rather than a JOIN because a thread still inside
SOCKET-ACCEPT cannot be woken by closing the listener, and a test that failed
early must not hang the run waiting for a thread that will never finish."
  (setf (mock-server-stopping server) t)
  (dolist (connection (mock-server-lingering server))
    (ignore-errors (usocket:socket-close connection)))
  (close-mock-listener server)
  (loop repeat 50
        while (bordeaux-threads:thread-alive-p (mock-server-thread server))
        do (sleep 0.01))
  (length (mock-server-requests server)))

(defmacro with-mock-server ((server respond &key (connections 1) linger) &body body)
  "Run BODY with SERVER answering CONNECTIONS requests through RESPOND.

The library's default proxy is bound off for the duration.  It defaults to
`HTTPS_PROXY' or `HTTP_PROXY' read when the library loads, so a host behind a
proxy would otherwise send a test's loopback request to that proxy and the mock
server would never see it.  The transport itself leaves the choice alone: this is
the test pinning the ambient state it depends on, not the transport refusing a
proxy."
  `(let ((dexador:*default-proxy* nil)
         (,server (start-mock-server ,respond :connections ,connections :linger ,linger)))
     (unwind-protect (progn ,@body)
       (stop-mock-server ,server))))
