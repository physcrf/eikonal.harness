;;;; transport.lisp --- the transport over a real socket
;;;;
;;;; Every test here drives HTTP-REQUEST against the mock server in server.lisp
;;;; and then asserts on two things: the response plist it answered, and the
;;;; bytes the server received.  The second is the one that a test of the seam
;;;; alone cannot make — the seam's own suite drives a fake transport, so only
;;;; these tests can say that a header reached the wire, that an octet body was
;;;; sent as octets, or that a redirect was left unfollowed.

(in-package #:dsh.util.http/tests)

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
    (is (eq at-cap (dsh.util.http::%refuse-over-cap at-cap 8)))
    (signals http-response-too-large-error
      (dsh.util.http::%refuse-over-cap over-cap 8))
    ;; the refusal names the bound and no declared length, which is what makes it
    ;; the same condition the declared arm raises
    (handler-case (dsh.util.http::%refuse-over-cap over-cap 8)
      (http-response-too-large-error (condition)
        (is (= 8 (http-response-too-large-error-max-bytes condition)))
        (is (null (http-response-too-large-error-declared condition)))))))
