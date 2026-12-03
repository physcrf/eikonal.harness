;;;; transport.lisp --- the transport over a real socket
;;;;
;;;; Every test here drives HTTP-REQUEST against the mock server in server.lisp
;;;; and then asserts on two things: the response plist it answered, and the
;;;; bytes the server received.  The second is the one that a test of the seam
;;;; alone cannot make — the seam's own suite drives a fake transport, so only
;;;; these tests can say that a header reached the wire, that an octet body was
;;;; sent as octets, or that a redirect was left unfollowed.

(in-package #:eikonal.harness.util.http/tests)

(in-suite http-suite)

(defun header-value (headers name)
  "The value of header NAME in HEADERS, or NIL.

The seam's own reader lives in `llm-deepseek' and this system may not depend on
it, so the walk is written here.  Names are compared without regard to case,
which is what the seam's reader does and what lets a test pass a spelling the
provider did not use."
  (loop for (key value) on headers by #'cddr
        when (and (stringp key) (string-equal key name)) return value))

(defun reply (status headers body)
  "A responder answering every request with STATUS, HEADERS and BODY."
  (lambda (method target request-headers request-body)
    (declare (ignore method target request-headers request-body))
    (values status headers body)))

(defun bytes (&rest octets)
  "OCTETS as an octet vector."
  (make-array (length octets)
              :element-type '(unsigned-byte 8)
              :initial-contents octets))

(test a-post-carries-its-octets-and-its-headers
  (with-mock-server (server (reply 200 '(("content-type" . "application/json"))
                                      "{\"ok\":true}"))
    ;; A general vector, which is the shape the seam's header shows for a body
    ;; and the shape the library would serialize as text rather than send.
    (let* ((sent #(123 34 97 34 125))          ; {"a"}
           (response (http-request
                      (list :url (concatenate 'string (mock-server-url server)
                                              "/chat/completions")
                            :method :post
                            :headers (list "authorization" "Bearer sk-test"
                                           "content-type" "application/json")
                            :body sent)))
           (received (first (mock-server-requests server))))
      (is (null (mock-server-errors server)) "the server answered without failing")
      (is (string= "POST" (getf received :method)))
      (is (string= "/chat/completions" (getf received :target)))
      (is (string= "Bearer sk-test"
                   (cdr (assoc "authorization" (getf received :headers)
                               :test #'string-equal))))
      (is (string= "application/json"
                   (cdr (assoc "content-type" (getf received :headers)
                               :test #'string-equal))))
      (is (equalp sent (getf received :body)) "the octets arrived as octets")
      (is (= 200 (getf response :status)))
      (is (string= "{\"ok\":true}" (getf response :body)))
      ;; A spelling the provider did not send, to pin the case-insensitivity the
      ;; seam's reader promises.
      (is (string= "application/json"
                   (header-value (getf response :headers) "Content-Type"))))))

(test a-rejection-is-a-response-not-a-failure
  (with-mock-server (server (reply 429 '(("retry-after" . "3")
                                         ("content-type" . "application/json"))
                                      "{\"error\":\"quota\"}"))
    (let ((response (http-request (list :url (mock-server-url server)
                                        :method :post
                                        :headers (list "content-type" "application/json")
                                        :body "{}"))))
      (is (null (mock-server-errors server)) "the server answered without failing")
      (is (= 429 (getf response :status)))
      (is (string= "{\"error\":\"quota\"}" (getf response :body)))
      (is (string= "3" (header-value (getf response :headers) "Retry-After"))))))

(test a-redirect-is-answered-rather-than-followed
  (with-mock-server (server (reply 302 '(("location" . "/elsewhere")) ""))
    (let ((response (http-request (list :url (mock-server-url server)
                                        :method :get))))
      (is (null (mock-server-errors server)) "the server answered without failing")
      (is (= 302 (getf response :status)))
      (is (string= "/elsewhere" (header-value (getf response :headers) "Location")))
      (is (= 1 (length (mock-server-requests server)))
          "one request reached the server, so the redirect was not followed"))))

(test a-compressed-body-arrives-decompressed
  ;; `hello' as a gzip member, produced once and carried here rather than
  ;; compressed in the test: chipz decompresses only.
  (let ((compressed (bytes 31 139 8 0 0 0 0 0 0 3 203 72 205 201 201 7
                           0 134 166 16 54 5 0 0 0)))
    (with-mock-server (server (reply 200 '(("content-encoding" . "gzip")
                                           ("content-type" . "text/event-stream"))
                                      compressed))
      (let ((response (http-request (list :url (mock-server-url server)
                                          :method :get))))
        (is (null (mock-server-errors server)) "the server answered without failing")
        (is (= 200 (getf response :status)))
        (is (string= "hello" (getf response :body)))))))

(test a-truncated-multi-byte-tail-is-text
  ;; The last octet opens a three-octet sequence that never arrives, which is
  ;; what a response cut mid-character looks like.  The seam asks the host to
  ;; resolve it, and resolving it means answering text rather than signalling.
  (with-mock-server (server (reply 200 '(("content-type" . "text/event-stream"))
                                      (bytes 104 105 226)))
    (let ((response (http-request (list :url (mock-server-url server)
                                        :method :get))))
      (is (null (mock-server-errors server)) "the server answered without failing")
      (is (= 200 (getf response :status)))
      (is (string= "hi" (subseq (getf response :body) 0 2)))
      (is (<= 3 (length (getf response :body)))))))

(test a-header-that-would-split-the-request-is-refused
  ;; No server: the refusal happens before a socket exists, which is the point
  ;; of refusing here rather than at the library.
  (signals http-invalid-header-error
    (http-request (list :url "http://127.0.0.1:1/"
                        :method :post
                        :headers (list "authorization"
                                       (format nil "Bearer ~c~cx" #\Return #\Newline))
                        :body "{}"))))

(test a-request-that-outlasts-the-deadline-is-abandoned
  ;; The library bounds a connect and each read but NOT a stalled request-body
  ;; write, and a peer that reads a request and answers nothing is the same stall
  ;; from the caller's side.  The transport's own bound is what stops the wait, so
  ;; the caller gets a condition it can classify instead of blocking forever.
  (with-mock-server (server (lambda (method target headers body)
                              (declare (ignore method target headers body))
                              (sleep 5)
                              (values 200 '(("content-type" . "application/json")) "{}")))
    (let ((condition
            (let ((*request-deadline-seconds* 0.3))
              (handler-case
                  (progn (http-request (list :url (concatenate 'string
                                                               (mock-server-url server)
                                                               "/slow")
                                             :method :get))
                         nil)
                (http-request-timeout-error (condition) condition)))))
      (is (typep condition 'http-request-timeout-error))
      (is (= 0.3 (http-request-timeout-error-seconds condition))))))

(test a-declared-over-length-answer-is-refused-before-its-body-is-read
  ;; The bound travels to the transport, so a model-controlled URL cannot make the
  ;; fetch provider hold an arbitrarily large answer: the server's own
  ;; `content-length' over the bound is refused without reading the body.
  (with-mock-server (server (reply 200 '(("content-type" . "text/plain"))
                                      (make-string 64 :initial-element #\a)))
    (signals http-response-too-large-error
      (http-request (list :url (mock-server-url server)
                          :method :get
                          :max-bytes 8)))))

(test a-bounded-body-the-read-had-to-cut-is-refused
  ;; The mock server always writes `content-length', so a live over-cap body with no
  ;; declared length cannot be driven through a socket here; what is checked
  ;; directly is the step that turns the bounded read's extra octet into a refusal.
  ;; Without it a response that declared nothing would be answered in part, and the
  ;; provider's `WEB_FETCH_TOO_LARGE' arm would be unreachable for that shape.
  (let ((at-cap (make-array 8 :element-type '(unsigned-byte 8) :initial-element 97))
        (over-cap (make-array 9 :element-type '(unsigned-byte 8) :initial-element 97)))
    (is (eq at-cap (eikonal.harness.util.http::%refuse-over-cap at-cap 8)))
    (signals http-response-too-large-error
      (eikonal.harness.util.http::%refuse-over-cap over-cap 8))
    ;; the refusal names the bound and no declared length, which is what makes it
    ;; the same condition the declared arm raises
    (handler-case (eikonal.harness.util.http::%refuse-over-cap over-cap 8)
      (http-response-too-large-error (condition)
        (is (= 8 (http-response-too-large-error-max-bytes condition)))
        (is (null (http-response-too-large-error-declared condition)))))))

;;; ---------------------------------------------------------------------------
;;; The streaming read
;;; ---------------------------------------------------------------------------
;;;
;;; A request that states `:ON-CHUNK' or `:IDLE-TIMEOUT-SECONDS' is read as it
;;; arrives, and is bounded per message rather than as one exchange.  The two
;;; halves of that are below: an answer that keeps arriving survives however long
;;; it takes overall, and one that goes silent is refused on the idle bound.  The
;;; other two cases pin what a streamed read needs — a decoder that spans a socket
;;; boundary, and a rejection that is still a response.

(defun elapsed-since (start)
  "Seconds since START, an INTERNAL-TIME-UNITS-PER-SECOND reading."
  (/ (- (get-internal-real-time) start) internal-time-units-per-second))

(test the-incremental-decoder-holds-a-torn-character-until-its-octets-arrive
  (let* ((decoder (eikonal.harness.util.http::make-utf8-chunk-decoder))
         (octets (babel:string-to-octets "a汉b" :encoding :utf-8)))
    ;; "a" is one octet, 汉 is three, "b" is one, so the split lands inside 汉.
    (is (string= "a" (eikonal.harness.util.http::utf8-chunk-text decoder (subseq octets 0 2))))
    (is (string= "" (eikonal.harness.util.http::utf8-chunk-text decoder (subseq octets 2 3))))
    (is (string= "汉b" (eikonal.harness.util.http::utf8-chunk-text decoder (subseq octets 3))))))

(test a-character-split-between-two-pieces-arrives-whole
  ;; A socket boundary is arbitrary, so a codepoint can be split between two reads.
  ;; The transport decodes across them, which is what keeps a caller's JSON reader
  ;; from seeing a replacement character where the provider sent one character.
  (let ((octets (babel:string-to-octets "他说：好" :encoding :utf-8)))
    (with-mock-server (server (reply 200 '(("content-type" . "text/event-stream"))
                                        (list (subseq octets 0 5) '(:sleep 0.05)
                                              (subseq octets 5))))
      (let ((response (http-request (list :url (mock-server-url server)
                                          :method :get
                                          :idle-timeout-seconds 2))))
        (is (string= "他说：好" (getf response :body)))
        (is (not (find #\Replacement_Character (getf response :body))))
        (is (null (mock-server-errors server)))))))

(test a-streamed-answer-arrives-in-pieces-and-answers-its-whole-body
  (with-mock-server (server (reply 200 '(("content-type" . "text/event-stream"))
                                      (list "alpha" '(:sleep 0.3) "beta")))
    (let* ((start (get-internal-real-time))
           (pieces '())
           (first-at nil)
           (response (http-request
                      (list :url (mock-server-url server)
                            :method :get
                            :idle-timeout-seconds 2
                            :on-chunk (lambda (piece)
                                        (unless first-at
                                          (setf first-at (elapsed-since start)))
                                        (push piece pieces))))))
      (is (eql 200 (getf response :status)))
      (is (string= "alphabeta" (getf response :body)))
      ;; The callback is the body's delivery as it arrives: the same text, in pieces.
      ;; REVERSE, not NREVERSE: the checks below read this list again, and a
      ;; destructive reversal leaves the variable pointing at the old tail.
      (is (string= (getf response :body)
                   (apply #'concatenate 'string (reverse pieces))))
      (is (> (length pieces) 1)
          "the answer arrived in ~a piece~:p: ~s"
          (length pieces) (reverse (copy-list pieces)))
      (is (< first-at 0.15) "the first piece arrived while the answer was still coming")
      (is (null (mock-server-errors server))))))

(test a-long-answer-that-keeps-arriving-is-not-interrupted-by-the-exchange-bound
  ;; The regression this pins: a whole-exchange bound kills an answer at exactly its
  ;; length even though data is arriving the whole time, which is the one shape a
  ;; long generation has — and killing it there is what made a turn stall and then
  ;; be retried every bound.  A caller that streams states the idle bound instead,
  ;; and only silence is refused.
  (with-mock-server (server (reply 200 '(("content-type" . "text/event-stream"))
                                      (list "a" '(:sleep 0.15) "b" '(:sleep 0.15)
                                            "c" '(:sleep 0.15) "d")))
    (let* ((*request-deadline-seconds* 0.2)
           (start (get-internal-real-time))
           (response (http-request (list :url (mock-server-url server)
                                         :method :get
                                         :idle-timeout-seconds 2
                                         :on-chunk (lambda (piece)
                                                     (declare (ignore piece)))))))
      (is (string= "abcd" (getf response :body)))
      (is (> (elapsed-since start) 0.2)
          "the answer outlasted the whole-exchange bound and was answered anyway")
      (is (null (mock-server-errors server))))))

(test a-stream-that-goes-silent-is-refused-on-the-idle-bound
  (with-mock-server (server (reply 200 '(("content-type" . "text/event-stream"))
                                      (list "a" '(:sleep 0.35) "b")))
    (let* ((start (get-internal-real-time))
           (condition (handler-case
                          (progn (http-request
                                  (list :url (mock-server-url server)
                                        :method :get
                                        :idle-timeout-seconds 0.1
                                        :on-chunk (lambda (piece)
                                                    (declare (ignore piece)))))
                                 nil)
                        (http-stream-idle-timeout-error (condition) condition))))
      (is (typep condition 'http-stream-idle-timeout-error))
      (is (= 0.1 (http-stream-idle-timeout-error-seconds condition)))
      (is (< (elapsed-since start) 0.3)
          "the refusal came on the idle bound, not after the server spoke again"))))

(test a-stream-without-a-response-head-is-refused-on-the-start-bound
  ;; The production stall this bounds: the request body write is parked in `poll'
  ;; and no status line ever arrives.  Waiting the provider's idle bound here would
  ;; report a stream that never started and leave the caller stuck for five
  ;; minutes; the start bound refuses the request in a fraction of that and names
  ;; the phase that failed.
  (with-mock-server (server (lambda (method target headers body)
                              (declare (ignore method target headers body))
                              (sleep 1.5)
                              (values 200 '(("content-type" . "text/event-stream"))
                                      "late")))
    (let* ((start (get-internal-real-time))
           (condition (handler-case
                          (progn (http-request
                                  (list :url (mock-server-url server)
                                        :method :get
                                        :idle-timeout-seconds 3
                                        :response-start-timeout-seconds 0.25
                                        :on-chunk (lambda (piece)
                                                    (declare (ignore piece)))))
                                 nil)
                        (http-stream-start-timeout-error (condition) condition))))
      (is (typep condition 'http-stream-start-timeout-error))
      (is (string= "HTTP_STREAM_START_TIMEOUT" (http-error-code condition)))
      (is (= 0.25 (http-request-timeout-error-seconds condition)))
      (is (< (elapsed-since start) 1.0)
          "the start bound ended the wait, not the provider idle bound"))))

(test the-start-bound-does-not-cut-a-stream-that-has-started
  ;; The start bound is for the head only.  Once the status and headers are in, a
  ;; slow body is the idle bound's business; a whole-answer start bound would cut
  ;; exactly the long generation it must not touch.
  (with-mock-server (server (reply 200 '(("content-type" . "text/event-stream"))
                                      (list "a" '(:sleep 1) "b")))
    (let ((response (http-request
                     (list :url (mock-server-url server)
                           :method :get
                           :idle-timeout-seconds 3
                           :response-start-timeout-seconds 0.4
                           :on-chunk (lambda (piece)
                                       (declare (ignore piece)))))))
      (is (eql 200 (getf response :status)))
      (is (string= "ab" (getf response :body))))))

(test a-streamed-rejection-is-a-response-with-its-body
  ;; The library signals for a 4xx; streaming does not change that a rejection is an
  ;; answer.  Its status, its headers and its body still reach the caller, which is
  ;; what the seam's own `retry-after' handling reads.
  (with-mock-server (server (reply 429 '(("content-type" . "application/json")
                                         ("retry-after" . "1"))
                                      (list "{\"error\":\"slow down\"}")))
    (let ((response (http-request (list :url (mock-server-url server)
                                        :method :get
                                        :idle-timeout-seconds 2
                                        :on-chunk (lambda (piece)
                                                    (declare (ignore piece)))))))
      (is (eql 429 (getf response :status)))
      (is (string= "1" (header-value (getf response :headers) "retry-after")))
      (is (string= "{\"error\":\"slow down\"}" (getf response :body))))))

(test a-streamed-response-head-reaches-the-caller-before-its-body
  ;; A caller that streams has to know whether the answer is a success before the
  ;; pieces mean anything: a rejection's body is a document about the failure, not
  ;; a stream of events.  The head is delivered before the first piece, and a
  ;; rejection carries its status and body like any other answer.
  (with-mock-server (server (reply 429 '(("content-type" . "application/json")
                                         ("retry-after" . "1"))
                                      (list "{\"error\":\"slow down\"}")))
    (let* ((events '())
           (response (http-request (list :url (mock-server-url server)
                                         :method :get
                                         :idle-timeout-seconds 2
                                         :on-response (lambda (status headers)
                                                        (push (list :head status
                                                                    (header-value headers
                                                                                  "retry-after"))
                                                              events))
                                         :on-chunk (lambda (piece)
                                                     (push (list :piece piece) events))))))
      (is (eql 429 (getf response :status)))
      (is (string= "{\"error\":\"slow down\"}" (getf response :body)))
      (is (equal (list :head 429 "1") (first (last events)))
          "the head arrived before the body pieces")
      (is (every (lambda (event) (eq :piece (first event)))
                 (butlast events))))))

;;; ---------------------------------------------------------------------------
;;; Chunked and kept-alive bodies
;;; ---------------------------------------------------------------------------
;;;
;;; A provider streaming events sends `transfer-encoding: chunked', and the library
;;; keeps the connection alive unless the response says otherwise: it then hands the
;;; body back wrapped in a class that implements no LISTEN.  Asking one is how the
;;; transport failed on a streamed turn whose answer was arriving, so the readiness
;;; test it uses between octets is pinned here from both sides — what the library
;;; hands back, and what the transport does with it.

(defun event-stream-headers (&optional (connection "close"))
  "The response headers a streaming provider sends, kept alive when CONNECTION says so."
  (append '(("content-type" . "text/event-stream")
            ("transfer-encoding" . "chunked"))
          (when connection (list (cons "connection" connection)))))

(test a-kept-alive-chunked-body-is-a-stream-that-implements-no-listen
  ;; The hazard itself, from the library's side: this is the class the failing
  ;; transport asked for LISTEN, and no method answers.  A readiness test of the
  ;; transport's own is what the next case drives; this one says why it is needed.
  (with-mock-server (server (reply 200 (event-stream-headers "keep-alive")
                                      (list "data: one" "data: two")))
    (multiple-value-bind (body status headers)
        (dex:request (mock-server-url server) :method :get
                                               :want-stream t :force-binary t)
      (declare (ignore headers))
      (unwind-protect
           (progn
             (is (eql 200 status))
             (is (typep body 'dexador.keep-alive-stream:keep-alive-chunked-stream)
                 "a kept-alive chunked body is wrapped: ~s" (type-of body))
             (is (null (compute-applicable-methods #'sb-gray:stream-listen
                                                   (list body)))
                 "the wrapper implements no LISTEN, so asking it signals")
             ;; The transport's own readiness test answers from the chunk the
             ;; stream has buffered, without asking for a method it may not have.
             (let ((ready-p (eikonal.harness.util.http::%input-ready-predicate body)))
               (is (eql (char-code #\d) (read-byte body)))
               (is (funcall ready-p)
                   "the rest of the chunk is buffered, so the next octet is ready")))
        (close body)))))

(test a-kept-alive-chunked-answer-streams-in-pieces
  ;; The regression: this body used to fail the moment the read asked whether more
  ;; had arrived, so a turn that had already received events settled as a transport
  ;; failure.  It is read like any other streamed answer now.
  (with-mock-server (server (reply 200 (event-stream-headers "keep-alive")
                                      (list "alpha" '(:sleep 0.2) "beta")))
    (let* ((pieces '())
           (response (http-request (list :url (mock-server-url server)
                                         :method :get
                                         :idle-timeout-seconds 2
                                         :on-chunk (lambda (piece) (push piece pieces))))))
      (is (null (mock-server-errors server)) "the server answered without failing")
      (is (eql 200 (getf response :status)))
      (is (string= "alphabeta" (getf response :body)))
      (is (string= "alphabeta" (apply #'concatenate 'string (reverse pieces))))
      (is (> (length pieces) 1)
          "the answer arrived in ~a piece~:p: ~s" (length pieces) (reverse pieces)))))

(test a-kept-alive-body-with-a-declared-length-streams
  ;; The other wrapper, and the shape the provider actually answered an error with:
  ;; a kept-alive reply that declares its length is wrapped too, and that wrapper has
  ;; no LISTEN either.  Its predicate must be built for the stream *beneath* it —
  ;; asking the wrapper is the same failure in a new place.
  (with-mock-server (server (reply 200 '(("content-type" . "application/json")
                                         ("connection" . "keep-alive"))
                                      (list "{\"a\":" '(:sleep 0.2) "1}")))
    (let* ((pieces '())
           (response (http-request (list :url (mock-server-url server)
                                         :method :get
                                         :idle-timeout-seconds 2
                                         :on-chunk (lambda (piece) (push piece pieces))))))
      (is (null (mock-server-errors server)) "the server answered without failing")
      (is (eql 200 (getf response :status)))
      (is (string= "{\"a\":1}" (getf response :body)))
      (is (string= (getf response :body)
                   (apply #'concatenate 'string (reverse pieces))))
      (is (> (length pieces) 1) "the answer arrived in pieces: ~s" (reverse pieces)))))

(test a-kept-alive-rejection-is-read-like-any-other-body
  ;; A rejection is read through the same drain, so the wrapper reaches it too — the
  ;; real provider answered the probe that found this with exactly this shape.
  (with-mock-server (server (reply 401 '(("content-type" . "application/json")
                                         ("connection" . "keep-alive"))
                                      "{\"error\":\"bad key\"}"))
    (let ((response (http-request (list :url (mock-server-url server)
                                        :method :get
                                        :idle-timeout-seconds 2
                                        :on-chunk (lambda (piece)
                                                    (declare (ignore piece)))))))
      (is (eql 401 (getf response :status)))
      (is (string= "{\"error\":\"bad key\"}" (getf response :body))))))

(test a-streamed-request-does-not-reuse-a-pooled-connection
  ;; The failure this pins, seen in production: the editor sat idle for hours, the
  ;; home router dropped the mapping under the kept-alive connection the library had
  ;; pooled, and the next turn's request body then sat in `poll' for the whole idle
  ;; bound — the turn produced nothing at all and was retried after a backoff.  The
  ;; library has no liveness check and no bound on a body write, so a streamed request
  ;; must not use a pooled connection at all.
  (with-mock-server (server (reply 200 (event-stream-headers "keep-alive") "data: x")
                            :connections 2 :linger t)
    (flet ((stream-once ()
             (http-request (list :url (mock-server-url server)
                                 :method :get
                                 :idle-timeout-seconds 5
                                 :on-chunk (lambda (piece)
                                             (declare (ignore piece)))))))
      (loop repeat 2
            do (let ((response (stream-once)))
                 (is (null (mock-server-errors server))
                     "the server answered without failing")
                 (is (eql 200 (getf response :status)))
                 (is (string= "data: x" (getf response :body))))))
    (is (= 2 (length (mock-server-requests server)))
        "each streamed request reached the server")
    ;; The first answer really was pooled — which is what makes the reuse possible
    ;; and the discard necessary — and the second request still opened its own
    ;; connection instead of writing into the connection the server is holding open
    ;; and not reading (that one would only answer the caller's idle bound).
    (is (= 1 (pool-size (mock-server-authority server)))
        "one answer is pooled for ~a" (mock-server-authority server))))

(test a-chunked-answer-arrives-in-pieces-rather-than-one-buffer
  ;; The chunked case without the wrapper, and a promptness case: CHUNGA's own LISTEN
  ;; blocks to refill the chunk, so batching through it would hold an arrived piece
  ;; until the next one came — or until the body ended, which is one piece for the
  ;; whole answer.  The readiness test asks whether the chunk is buffered instead.
  (with-mock-server (server (reply 200 (event-stream-headers)
                                      (list "alpha" '(:sleep 0.2) "beta")))
    (let* ((pieces '())
           (response (http-request (list :url (mock-server-url server)
                                         :method :get
                                         :idle-timeout-seconds 2
                                         :on-chunk (lambda (piece) (push piece pieces))))))
      (is (null (mock-server-errors server)) "the server answered without failing")
      (is (string= "alphabeta" (getf response :body)))
      (is (string= "alphabeta" (apply #'concatenate 'string (reverse pieces))))
      (is (> (length pieces) 1)
          "the first piece was delivered before the second was written: ~s"
          (reverse pieces)))))

;;; ---------------------------------------------------------------------------
;;; B2: 取消
;;; ---------------------------------------------------------------------------

(test an-aborted-signal-stops-a-stream-it-no-longer-needs
  (with-mock-server (server (reply 200 '(("content-type" . "text/event-stream"))
                                      (list "alpha" '(:sleep 5) "beta")))
    (let* ((signal (eikonal.harness.util.timeout:make-abort-signal))
           (start (get-internal-real-time))
           (condition
             (handler-case
                 (progn
                   (http-request
                    (list :url (mock-server-url server)
                          :method :get
                          :idle-timeout-seconds 30
                          :signal signal
                          :on-chunk (lambda (piece)
                                      (declare (ignore piece))
                                      (eikonal.harness.util.timeout:abort-signal-abort
                                       signal (list :kind :user)))))
                   nil)
               (http-request-aborted-error (caught) caught))))
      (is (typep condition 'http-request-aborted-error))
      (is (< (elapsed-since start) 2)
          "abort must not wait for the idle bound or the next piece"))))

(test an-aborted-signal-stops-a-capped-body
  ;; B2 non-streaming: the capped whole read used to check the signal only before
  ;; opening the socket.  The abort hook now closes the stream, so a body that is
  ;; still arriving stops without waiting for the idle/whole-request bound.
  (with-mock-server (server (reply 200 '(("content-type" . "text/plain"))
                                    (list "alpha" '(:sleep 5) "beta")))
    (let* ((signal (eikonal.harness.util.timeout:make-abort-signal))
           (start (get-internal-real-time))
           (aborter (sb-thread:make-thread
                     (lambda ()
                       (sleep 0.3)
                       (eikonal.harness.util.timeout:abort-signal-abort
                        signal (list :kind :user)))
                     :name "capped abort"))
           (condition
             (handler-case
                 (progn
                   (http-request
                    (list :url (mock-server-url server)
                          :method :get
                          :max-bytes 1000000
                          :signal signal))
                   nil)
               (http-request-aborted-error (caught) caught))))
      (sb-thread:join-thread aborter)
      (is (typep condition 'http-request-aborted-error))
      (is (< (elapsed-since start) 2)
          "abort must not wait for the whole body or the request bound"))))

(defun http-request-thread-count ()
  (count-if (lambda (thread)
              (search "dsh http request"
                      (or (sb-thread:thread-name thread) "")))
            (sb-thread:list-all-threads)))

(test a-timed-out-capped-request-reclaims-its-reader-thread
  ;; B2: the whole-body deadline used to abandon its request thread forever.
  ;; The capped read now watches a signal the deadline aborts, which closes the
  ;; stream and lets the thread unwind.
  (with-mock-server (server (reply 200 '(("content-type" . "text/plain"))
                                    (list "alpha" '(:sleep 5) "beta")))
    (let ((before (http-request-thread-count)))
      (signals http-request-timeout-error
        (let ((*request-deadline-seconds* 0.3))
          (http-request (list :url (mock-server-url server)
                              :method :get
                              :max-bytes 1000000))))
      (sleep 1.5)
      (is (<= (- (http-request-thread-count) before) 0)
          "the timed-out reader thread must be gone"))))

(test an-already-aborted-request-never-opens-a-socket
  (let* ((signal (eikonal.harness.util.timeout:make-abort-signal))
         (start (get-internal-real-time)))
    (eikonal.harness.util.timeout:abort-signal-abort signal (list :kind :user))
    (signals http-request-aborted-error
      (http-request (list :url "http://127.0.0.1:1/"
                          :method :get
                          :signal signal)))
    (is (< (elapsed-since start) 1))))
