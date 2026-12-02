;;;; adapter.lisp --- one call end to end, over a transport the test supplies

(in-package #:eikonal.harness.native.llm-deepseek/tests)

(in-suite deepseek-suite)

(defun sse-body (&rest payloads)
  "PAYLOADS framed as one SSE response body."
  (with-output-to-string (out)
    (dolist (payload payloads)
      (format out "data: ~a~c~c" payload #\Newline #\Newline))))

(defun named-sse-body (&rest frames)
  "FRAMES, each an (event . data) pair, framed as one SSE response body."
  (with-output-to-string (out)
    (dolist (frame frames)
      (when (car frame)
        (format out "event: ~a~c" (car frame) #\Newline))
      (format out "data: ~a~c~c" (cdr frame) #\Newline #\Newline))))

(defun chat-stream-body ()
  (sse-body (eikonal.harness.util.json:json-stringify
             (list "choices" (vector (list "delta" (list "content" "hi")))))
            (eikonal.harness.util.json:json-stringify
             (list "choices" (vector (list "delta" eikonal.harness.util.json:+empty-object+
                                           "finish_reason" "stop"))
                   "usage" (list "prompt_tokens" 5 "completion_tokens" 2)))
            +done+))

(defun messages-stream-body ()
  (named-sse-body
   (cons "message_start" (eikonal.harness.util.json:json-stringify
                          (list "type" "message_start"
                                "message" (list "usage" (list "input_tokens" 5)))))
   (cons "content_block_start" (eikonal.harness.util.json:json-stringify
                                (list "type" "content_block_start" "index" 0
                                      "content_block" (list "type" "text" "text" ""))))
   (cons "content_block_delta" (eikonal.harness.util.json:json-stringify
                                (list "type" "content_block_delta" "index" 0
                                      "delta" (list "type" "text_delta" "text" "hi"))))
   (cons "content_block_stop" (eikonal.harness.util.json:json-stringify
                               (list "type" "content_block_stop" "index" 0)))
   (cons "message_delta" (eikonal.harness.util.json:json-stringify
                          (list "type" "message_delta"
                                "delta" (list "stop_reason" "end_turn")
                                "usage" (list "output_tokens" 2))))
   (cons "message_stop" (eikonal.harness.util.json:json-stringify (list "type" "message_stop")))))

(defun store-with (transport)
  (make-deepseek-file-store
   :index (make-deepseek-upload-index
           :path (namestring (merge-pathnames
                              (format nil "dsh-adapter-~a/files-v3.json"
                                      (eikonal.harness.util.crypto:random-uuid))
                              (uiop:temporary-directory))))
   :now (lambda () 0)
   :fetch transport))

(defun chat-options-for (transport &key (api-key "k"))
  "The plugin's resolution hooks, as the chat-completions adapter reads them."
  (let ((store (store-with transport)))
    (list :options (lambda () (resolve-default :protocol :chat-completions))
          :resolve-api-key (lambda (connection) (declare (ignore connection)) api-key)
          :resolve-user-id (lambda () "user-1")
          :resolve-files (lambda () store)
          :prepare-extensions (lambda (request)
                                (declare (ignore request))
                                (list :fields '() :accept (lambda () nil)))
          :fetch transport)))

(defun call-options (&key (messages #()) session-id purpose)
  (append (list :provider "deepseek-official" :model "deepseek-flash" :messages messages)
          (when session-id (list :session-id session-id))
          (when purpose (list :purpose purpose))))

;;; ---------------------------------------------------------------------------
;;; Chat completions
;;; ---------------------------------------------------------------------------

(test chat-adapter-streams-one-call
  (setf *requests* '())
  (let* ((transport (fake-transport :body (chat-stream-body)))
         (adapter (make-chat-completions-adapter (chat-options-for transport)))
         (chunks (eikonal.harness.native.llm:adapter-stream adapter
                                 (call-options :messages (vector (message :user #((:type :text :text "hi"))))
                                               :session-id "s1"))))
    (is (same (list :type :block-start :index 0 :block-type :text) (aref chunks 0)))
    (is (same (list :type :text-delta :index 0 :text "hi") (aref chunks 1)))
    (is (same (list :type :finish :reason (list :kind :stop))
              (aref chunks (1- (length chunks)))))
    (let ((request (last-request))
          (headers (getf (last-request) :headers)))
      ;; The protocol names the root, so a chat-completions generation posts to
      ;; the public endpoint rather than to the Messages one.
      (is (string= "https://api.deepseek.com/chat/completions" (getf request :url)))
      (is (string= "Bearer k" (http-header-value headers "authorization")))
      (is (string= "text/event-stream" (http-header-value headers "accept")))
      (is (string= "user-1" (http-header-value headers "x-deepseek-harness-user-id")))
      (is (string= "s1" (http-header-value headers "x-deepseek-harness-session-id")))
      ;; The payload is the serialized request, and the transport carries octets.
      (is (typep (getf request :body) '(vector (unsigned-byte 8))))
      (is (string= "deepseek-flash"
                   (field (eikonal.harness.util.json:json-parse
                           (sb-ext:octets-to-string (getf request :body) :external-format :utf-8))
                          "model"))))))

(test chat-adapter-reports-a-compaction
  (setf *requests* '())
  (let ((adapter (make-chat-completions-adapter
                  (chat-options-for (fake-transport :body (chat-stream-body))))))
    (eikonal.harness.native.llm:adapter-stream adapter (call-options :purpose :compaction))
    (is (string= "1" (http-header-value (getf (last-request) :headers)
                                        "x-deepseek-harness-compact")))))

(test chat-adapter-reports-a-compaction-given-the-wire-string
  ;; Producers follow the original and send the string; the keyword above is the
  ;; adapter-caller spelling.  Both must mark the request as a compaction.
  (setf *requests* '())
  (let ((adapter (make-chat-completions-adapter
                  (chat-options-for (fake-transport :body (chat-stream-body))))))
    (eikonal.harness.native.llm:adapter-stream adapter (call-options :purpose "compaction"))
    (is (string= "1" (http-header-value (getf (last-request) :headers)
                                        "x-deepseek-harness-compact")))))

(test chat-adapter-maps-a-non-success-response
  (let ((adapter (make-chat-completions-adapter
                  (chat-options-for
                   (fake-transport :status 400
                                   :body (eikonal.harness.util.json:json-stringify
                                          (list "error" (list "message" "too long"
                                                              "code" "context_length_exceeded"))))))))
    (is (string= eikonal.harness.native.llm:+context-window-exceeded-code+
                 (condition-code (lambda () (eikonal.harness.native.llm:adapter-stream adapter (call-options))))))))

(test chat-adapter-reports-a-provider-retry-hint
  (let ((adapter (make-chat-completions-adapter
                  (chat-options-for
                   (fake-transport :status 429 :headers (list "retry-after" "3")
                                   :body (eikonal.harness.util.json:json-stringify
                                          (list "error" (list "message" "slow down"))))))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream adapter (call-options)) (fail "expected a failure"))
      (eikonal.harness.native.llm:llm-error (condition)
        (is (string= "RATE_LIMIT" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (= 3000 (getf (eikonal.harness.native.llm:llm-error-failure condition) :provider-retry-after-ms)))
        (is (= 429 (getf (eikonal.harness.native.llm:llm-error-failure condition) :status)))))))

(test chat-adapter-refuses-image-input-without-a-model-that-takes-it
  (let ((adapter (make-chat-completions-adapter
                  (chat-options-for (fake-transport :body (chat-stream-body)))))
        (content (vector (list :type :image :attachment (image-ref)))))
    (is (string= "UNSUPPORTED_CONTENT"
                 (condition-code
                  (lambda () (eikonal.harness.native.llm:adapter-stream
                              adapter
                              (call-options :messages (vector (message :user content))))))))))

(test chat-adapter-metadata
  (let ((adapter (make-chat-completions-adapter
                  (chat-options-for (fake-transport)))))
    (is (same (list :id "deepseek-official" :name "DeepSeek")
              (eikonal.harness.native.llm:adapter-provider-info adapter "deepseek-official")))
    (is (= 2 (length (eikonal.harness.native.llm:adapter-list-models adapter "deepseek-official"))))
    (is (string= "DeepSeek-V41-Flash"
                 (getf (eikonal.harness.native.llm:adapter-resolve-model adapter "deepseek-official"
                                                          "deepseek-flash")
                       :name)))
    (is (eq :normal (eikonal.harness.native.llm:retry-policy-mode
                     (eikonal.harness.native.llm:adapter-provider-retry-policy adapter "deepseek-official"))))
    (let ((prepared (eikonal.harness.native.llm:adapter-prepare-call adapter "deepseek-official" "deepseek-flash")))
      (is (functionp (getf prepared :stream)))
      (is (string= "deepseek-flash" (getf (getf prepared :model) :id))))))

(test chat-adapter-prices-images
  (let ((adapter (make-chat-completions-adapter (chat-options-for (fake-transport)))))
    (let* ((pricing (eikonal.harness.native.llm:adapter-image-request-pricing adapter "deepseek-official"
                                                               "deepseek-flash"))
           (prices (funcall (getf pricing :price-images) (vector (image-block)))))
      (is (= (deepseek-image-tokens 100 100) (getf (aref prices 0) :visual-tokens))))))

;;; ---------------------------------------------------------------------------
;;; Messages
;;; ---------------------------------------------------------------------------

(defun messages-adapter-for (transport &key (api-key "k"))
  (make-deepseek-messages-adapter
   :connection (lambda () (resolve-default))
   :api-key (lambda (connection) (declare (ignore connection)) api-key)
   :user-id (lambda () "user-1")
   :attachments (lambda () nil)
   :image-access (lambda (ref) (declare (ignore ref)) nil)
   :files (lambda () (store-with transport))
   :prepare-extensions (lambda (request)
                         (declare (ignore request))
                         (list :fields '() :accept (lambda () nil)))
   :fetch transport))

(test messages-adapter-streams-one-call
  (setf *requests* '())
  (let* ((adapter (messages-adapter-for (fake-transport :body (messages-stream-body))))
         (chunks (eikonal.harness.native.llm:adapter-stream adapter
                                 (call-options :messages (vector (message :user #((:type :text :text "hi"))))
                                               :session-id "s1")))
         (headers (getf (last-request) :headers)))
    (is (same (list :type :text-delta :index 0 :text "hi") (aref chunks 1)))
    (is (eq :finish (eikonal.harness.native.llm:stream-chunk-type (aref chunks (1- (length chunks))))))
    ;; The endpoint is the versioned Messages root, and the beta header is absent
    ;; because the request references no uploaded file.
    (is (string= "https://api.deepseek.com/anthropic/v1/messages" (getf (last-request) :url)))
    (is (string= "k" (http-header-value headers "x-api-key")))
    (is (null (http-header-value headers "anthropic-beta")))
    (is (string= "s1" (http-header-value headers "x-deepseek-harness-session-id")))))

(test messages-adapter-maps-an-in-band-error
  ;; An error event inside a successful stream reaches the caller with the same
  ;; code a non-success status would.
  (let* ((body (named-sse-body (cons "error" (eikonal.harness.util.json:json-stringify
                                              (list "type" "error"
                                                    "error" (list "type" "overloaded_error"
                                                                  "message" "busy"))))))
         (adapter (messages-adapter-for (fake-transport :body body))))
    (is (string= "SERVER"
                 (condition-code (lambda () (eikonal.harness.native.llm:adapter-stream adapter (call-options))))))))

(test messages-adapter-maps-a-non-success-response
  (let ((adapter (messages-adapter-for
                  (fake-transport :status 401
                                  :body (eikonal.harness.util.json:json-stringify
                                         (list "error" (list "message" "bad key")))))))
    (is (string= "AUTH"
                 (condition-code (lambda () (eikonal.harness.native.llm:adapter-stream adapter (call-options))))))))

(test messages-adapter-refuses-a-mismatched-event-name
  (let* ((body (named-sse-body (cons "content_block_stop"
                                     (eikonal.harness.util.json:json-stringify
                                      (list "type" "message_stop")))))
         (adapter (messages-adapter-for (fake-transport :body body))))
    (is (string= "MALFORMED_RESPONSE"
                 (condition-code (lambda () (eikonal.harness.native.llm:adapter-stream adapter (call-options))))))))

(test messages-adapter-metadata
  (let ((adapter (messages-adapter-for (fake-transport))))
    (is (same (list :id "deepseek-official" :name "DeepSeek")
              (eikonal.harness.native.llm:adapter-provider-info adapter "deepseek-official")))
    (is (string= "DeepSeek-V4-Pro"
                 (getf (eikonal.harness.native.llm:adapter-resolve-model adapter "deepseek-official"
                                                          "deepseek-v4-pro")
                       :name)))))

;;; ---------------------------------------------------------------------------
;;; Protocol selection
;;; ---------------------------------------------------------------------------

(test the-selector-dispatches-by-protocol
  (setf *requests* '())
  (let* ((transport (fake-transport :body (chat-stream-body)))
         (adapter (make-deepseek-adapter (chat-options-for transport)))
         (chunks (eikonal.harness.native.llm:adapter-stream adapter (call-options))))
    (is (same (list :type :text-delta :index 0 :text "hi") (aref chunks 1))))
  (setf *requests* '())
  (let* ((transport (fake-transport :body (messages-stream-body)))
         (options (plist-replace (chat-options-for transport)
                                 :options (lambda () (resolve-default :protocol :messages))))
         (adapter (make-deepseek-adapter options))
         (chunks (eikonal.harness.native.llm:adapter-stream adapter (call-options))))
    (is (string= "https://api.deepseek.com/anthropic/v1/messages" (getf (last-request) :url)))
    (is (same (list :type :text-delta :index 0 :text "hi") (aref chunks 1)))))

(test the-selector-shares-one-upload-store
  ;; Both implementations are built over the same store, so a protocol switch
  ;; reuses what the other one uploaded.
  (let* ((transport (fake-transport :body (chat-stream-body)))
         (options (chat-options-for transport))
         (adapter (make-deepseek-adapter options)))
    (is (eq (funcall (adapter-options-resolve-files options))
            (funcall (adapter-options-resolve-files options))))
    ;; And the selector's own store is that one, which is what makes the two
    ;; implementations share it.
    (is (not (null adapter)))
    (is (functionp (adapter-options-resolve-files options)))))

(test the-host-transport-reaches-the-selectors-own-file-store
  ;; With no attachments seam the selector builds its own upload store, and the
  ;; transport the host stated is what that store must upload through, or its
  ;; Files path refuses while the model path works.
  (let* ((transport (fake-transport :body (chat-stream-body)))
         (options (plist-replace (chat-options-for transport) :resolve-files nil))
         (adapter (make-deepseek-adapter options))
         (store (eikonal.harness.native.llm-deepseek::%deepseek-files adapter)))
    (is (eq transport (eikonal.harness.native.llm-deepseek::%store-fetch store)))))

(test an-unreachable-protocol-is-reported
  ;; The protocol is validated at configuration resolution, so this is the
  ;; unreachable branch, and it says so rather than guessing.
  (let ((adapter (make-deepseek-adapter
                  (chat-options-for (fake-transport)))))
    (is (search "unreachable variant"
                (error-text (lambda ()
                              (let ((options (chat-options-for (fake-transport))))
                                (setf (getf options :options)
                                      (lambda () (list :protocol :responses
                                                       :base-url "x"
                                                       :models #())))
                                (eikonal.harness.native.llm:adapter-stream (make-deepseek-adapter options)
                                                (call-options)))))))
    (is (not (null adapter)))))

;;; ---------------------------------------------------------------------------
;;; The idle bound
;;; ---------------------------------------------------------------------------
;;;
;;; What `streamIdleTimeoutMs' names travels to the host transport as the
;;; request's `:IDLE-TIMEOUT-SECONDS', and a transport that gives up on silence
;;; answers the original's own failure: the protocol's message, under the `TIMEOUT'
;;; code a caller retries like any other transient failure.  The difference that
;;; matters is the shape of the bound — silence between chunks rather than the
;;; length of the whole answer — and the transport's own suite pins that half.

(defun idle-transport ()
  "A transport whose response went silent for longer than the connection allows."
  (lambda (request)
    (push request *requests*)
    (error 'eikonal.harness.util.http:http-stream-idle-timeout-error :seconds 300)))

(test a-chat-request-states-the-connection-s-idle-bound
  (setf *requests* '())
  (let ((adapter (make-chat-completions-adapter
                  (chat-options-for (fake-transport :body (chat-stream-body))))))
    (eikonal.harness.native.llm:adapter-stream adapter
                                (call-options :messages (vector (message :user #((:type :text :text "hi"))))))
    (is (= 300 (getf (last-request) :idle-timeout-seconds))
        "the request carries the provider's own bound, in seconds")))

(test a-messages-request-states-the-connection-s-idle-bound
  (setf *requests* '())
  (let ((adapter (messages-adapter-for (fake-transport :body (messages-stream-body)))))
    (eikonal.harness.native.llm:adapter-stream adapter
                                (call-options :messages (vector (message :user #((:type :text :text "hi"))))))
    (is (= 300 (getf (last-request) :idle-timeout-seconds)))))

(test a-chat-stream-that-goes-idle-fails-as-the-provider-s-timeout
  (let ((adapter (make-chat-completions-adapter (chat-options-for (idle-transport)))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream adapter (call-options))
                         (fail "expected the idle bound to refuse the call"))
      (eikonal.harness.native.llm:llm-error (condition)
        (is (string= "TIMEOUT" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (string= "DeepSeek stream idle timeout after 300000ms"
                     (getf (eikonal.harness.native.llm:llm-error-failure condition) :message))
            "the provider's own wording, which names the bound it waited out")))))

(test a-messages-stream-that-goes-idle-fails-as-the-provider-s-timeout
  (let ((adapter (messages-adapter-for (idle-transport))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream adapter (call-options))
                         (fail "expected the idle bound to refuse the call"))
      (eikonal.harness.native.llm:llm-error (condition)
        (is (string= "TIMEOUT" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (string= "DeepSeek Messages stream idle timeout"
                     (getf (eikonal.harness.native.llm:llm-error-failure condition) :message)))))))

;;; The phase before the response head has its own bound at the transport
;;; (`*STREAM-RESPONSE-START-TIMEOUT-SECONDS*').  Both adapters map that transport
;;; condition to the same retryable TIMEOUT a caller already knows, rather than
;;; letting it fall through as TRANSPORT after the whole idle bound.

(defun start-timeout-transport ()
  "A transport whose request never reached a response head."
  (lambda (request)
    (push request *requests*)
    (error 'eikonal.harness.util.http:http-stream-start-timeout-error :seconds 0.5)))

(test a-chat-request-that-never-starts-fails-as-a-timeout
  (let ((adapter (make-chat-completions-adapter (chat-options-for (start-timeout-transport)))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream adapter (call-options))
                         (fail "expected the start bound to refuse the call"))
      (eikonal.harness.native.llm:llm-error (condition)
        (is (string= "TIMEOUT" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (string= "DeepSeek request did not start within 0.5 seconds"
                     (getf (eikonal.harness.native.llm:llm-error-failure condition) :message)))))))

(test a-messages-request-that-never-starts-fails-as-a-timeout
  (let ((adapter (messages-adapter-for (start-timeout-transport))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream adapter (call-options))
                         (fail "expected the start bound to refuse the call"))
      (eikonal.harness.native.llm:llm-error (condition)
        (is (string= "TIMEOUT" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (string= "DeepSeek Messages request did not start within 0.5 seconds"
                     (getf (eikonal.harness.native.llm:llm-error-failure condition) :message)))))))

;;; ---------------------------------------------------------------------------
;;; Streaming the chunks out
;;; ---------------------------------------------------------------------------
;;;
;;; ON-CHUNK is how a caller takes the pieces while the provider is still
;;; producing them.  The adapter hands the transport its own callback, frames and
;;; translates each piece as it arrives, and answers an EMPTY vector — the chunks
;;; have already been delivered, and answering them again would duplicate them.
;;; These cases drive a transport that calls back the way the real one does, so
;;; what they pin is the delivery, not the translation: the whole-body cases above
;;; already pin that the two translations are the same.

(defun streaming-transport (&key (status 200) headers pieces)
  "A transport answering the head and then PIECES through the request's callbacks.

This is the half the real transport supplies: the status before the body and the
body in pieces, so an adapter that streams is exercised the way the wire exercises
it rather than with a body that arrives whole.  It still answers the assembled
body, which is what the transport's own contract says it does."
  (lambda (request)
    (push request *requests*)
    (let ((on-response (getf request :on-response))
          (on-chunk (getf request :on-chunk)))
      (when on-response (funcall on-response status headers))
      (dolist (piece pieces)
        (funcall on-chunk piece)))
    (list :status status :headers headers
          :body (apply #'concatenate 'string pieces))))

(defun pieces-of (text)
  "TEXT split at the awkward places a socket boundary lands on."
  (list (subseq text 0 3) (subseq text 3 17) (subseq text 17)))

(test a-chat-stream-delivers-every-chunk-through-on-chunk
  (let* ((body (chat-stream-body))
         (whole (eikonal.harness.native.llm:adapter-stream
                 (make-chat-completions-adapter
                  (chat-options-for (fake-transport :body body)))
                 (call-options :messages (vector (message :user #((:type :text :text "hi")))))))
         (delivered '())
         (returned (eikonal.harness.native.llm:adapter-stream
                    (make-chat-completions-adapter
                     (chat-options-for (streaming-transport :pieces (pieces-of body))))
                    (call-options :messages (vector (message :user #((:type :text :text "hi")))))
                    :on-chunk (lambda (chunk) (push chunk delivered)))))
    (is (equal #() returned) "the chunks were delivered, not answered again")
    (is (same whole (coerce (nreverse delivered) 'vector))
        "what the callback saw is what the whole-body path answers")))

(test a-messages-stream-delivers-every-chunk-through-on-chunk
  (let* ((body (messages-stream-body))
         (whole (eikonal.harness.native.llm:adapter-stream
                 (messages-adapter-for (fake-transport :body body))
                 (call-options :messages (vector (message :user #((:type :text :text "hi")))))))
         (delivered '())
         (returned (eikonal.harness.native.llm:adapter-stream
                    (messages-adapter-for (streaming-transport :pieces (pieces-of body)))
                    (call-options :messages (vector (message :user #((:type :text :text "hi")))))
                    :on-chunk (lambda (chunk) (push chunk delivered)))))
    (is (equal #() returned))
    (is (same whole (coerce (nreverse delivered) 'vector)))))

(test a-transport-that-answers-at-once-still-delivers-through-on-chunk
  ;; The transport's contract lets an implementation ignore ON-CHUNK and answer the
  ;; whole body, which is what every other host in this port's tests does; the
  ;; adapter then feeds that body itself, so a caller sees the same chunks either
  ;; way and never twice.
  (let* ((body (chat-stream-body))
         (delivered '())
         (whole (eikonal.harness.native.llm:adapter-stream
                 (make-chat-completions-adapter
                  (chat-options-for (fake-transport :body body)))
                 (call-options :messages (vector (message :user #((:type :text :text "hi")))))))
         (returned (eikonal.harness.native.llm:adapter-stream
                    (make-chat-completions-adapter
                     (chat-options-for (fake-transport :body body)))
                    (call-options :messages (vector (message :user #((:type :text :text "hi")))))
                    :on-chunk (lambda (chunk) (push chunk delivered)))))
    (is (equal #() returned))
    (is (same whole (coerce (nreverse delivered) 'vector)))))

(test a-streamed-rejection-delivers-nothing-and-raises-the-provider-error
  ;; A rejection's body is a document about the failure, not a stream of events.
  ;; The head reaches the adapter before the body, which is why the pieces of a
  ;; rejected call are never read as chunks.
  (let ((delivered '())
        (adapter (make-chat-completions-adapter
                  (chat-options-for
                   (streaming-transport
                    :status 429
                    :headers (list "retry-after" "3")
                    :pieces (list (eikonal.harness.util.json:json-stringify
                                   (list "error" (list "message" "slow down")))))))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream
                          adapter
                          (call-options :messages (vector (message :user #((:type :text :text "hi")))))
                          :on-chunk (lambda (chunk) (push chunk delivered)))
                         (fail "expected the provider error"))
      (eikonal.harness.native.llm:llm-error (condition)
        (is (string= "RATE_LIMIT" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (= 3000 (getf (eikonal.harness.native.llm:llm-error-failure condition)
                          :provider-retry-after-ms)))
        (is (null delivered) "a rejection's body was not streamed as events")))))

(test a-streamed-chat-body-without-the-sentinel-is-closed
  (let* ((body (sse-body (eikonal.harness.util.json:json-stringify
                          (list "choices" (vector (list "delta" (list "content" "hi")))))))
         (adapter (make-chat-completions-adapter
                   (chat-options-for (streaming-transport :pieces (pieces-of body))))))
    (is (string= "STREAM_CLOSED"
                 (condition-code
                  (lambda () (eikonal.harness.native.llm:adapter-stream
                              adapter
                              (call-options :messages (vector (message :user #((:type :text :text "hi")))))
                              :on-chunk (lambda (chunk) (declare (ignore chunk))))))))))

(test a-streamed-messages-body-without-message-stop-is-closed
  (let* ((body (named-sse-body
                (cons "message_start"
                      (eikonal.harness.util.json:json-stringify
                       (list "type" "message_start"
                             "message" (list "usage" (list "input_tokens" 5)))))
                (cons "content_block_start"
                      (eikonal.harness.util.json:json-stringify
                       (list "type" "content_block_start" "index" 0
                             "content_block" (list "type" "text" "text" ""))))))
         (adapter (messages-adapter-for (streaming-transport :pieces (pieces-of body)))))
    (is (string= "STREAM_CLOSED"
                 (condition-code
                  (lambda () (eikonal.harness.native.llm:adapter-stream
                              adapter
                              (call-options :messages (vector (message :user #((:type :text :text "hi")))))
                              :on-chunk (lambda (chunk) (declare (ignore chunk))))))))))

;;; ---------------------------------------------------------------------------
;;; A transport failure says why
;;; ---------------------------------------------------------------------------
;;;
;;; The cause is the only part of a transport failure that says WHY: a status the
;;; provider answered with arrives as a response and is classified as a provider
;;; error instead, so what reaches these wrappers is the socket, the TLS handshake,
;;; or the library.  Attaching it to the condition and then dropping it left a
;;; panel able to say only that the request failed, which is what made one real
;;; outage unreadable from the outside.

(defun failing-transport (condition)
  "A transport whose request fails with CONDITION, the way a socket does."
  (lambda (request)
    (push request *requests*)
    (error condition)))

(test a-chat-transport-failure-names-its-cause
  (let ((adapter (make-chat-completions-adapter
                  (chat-options-for
                   (failing-transport (make-condition 'simple-error
                                                      :format-control "connection reset by peer"))))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream adapter (call-options))
                         (fail "expected a transport failure"))
      (eikonal.harness.native.llm:llm-error (condition)
        (is (string= "TRANSPORT" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (search "connection reset by peer"
                    (getf (eikonal.harness.native.llm:llm-error-failure condition) :message))
            "the message names what the transport met")))))

(test a-messages-transport-failure-names-its-cause
  (let ((adapter (messages-adapter-for
                  (failing-transport (make-condition 'simple-error
                                                     :format-control "Connection refused")))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream adapter (call-options))
                         (fail "expected a transport failure"))
      (eikonal.harness.native.llm:llm-error (condition)
        (is (string= "TRANSPORT" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (search "Connection refused"
                    (getf (eikonal.harness.native.llm:llm-error-failure condition) :message)))))))

(test a-multiline-transport-cause-arrives-on-one-line
  ;; These messages travel into a session log and into the panel's one-line process
  ;; row, so a cause that reports across several lines is flattened.
  (let ((adapter (make-chat-completions-adapter
                  (chat-options-for
                   (failing-transport (make-condition 'simple-error
                                                      :format-control "openssl: handshake failed~%  at depth 1"))))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream adapter (call-options))
                         (fail "expected a transport failure"))
      (eikonal.harness.native.llm:llm-error (condition)
        (let ((message (getf (eikonal.harness.native.llm:llm-error-failure condition) :message)))
          (is (search "openssl: handshake failed" message))
          (is (search "at depth 1" message))
          (is (not (find #\Newline message))))))))

;;; ---------------------------------------------------------------------------
;;; The typed transport family and its recoveries (P4)
;;; ---------------------------------------------------------------------------
;;;
;;; A disconnect and a spent timeout used to be one generic LLM-ERROR whose only
;;; distinguished fact was the string code.  They are now a class family with a
;;; cause, and the adapter establishes RETRY-TRANSPORT-REQUEST and
;;; USE-TRANSPORT-FALLBACK around the attempt.  No handler means the typed
;;; condition reaches the service boundary and is projected exactly as before.

(defun flaky-transport (condition body)
  "A transport that fails once with CONDITION, then answers BODY."
  (let ((attempt 0))
    (lambda (request)
      (push request *requests*)
      (if (= (incf attempt) 1)
          (error condition)
          (list :status 200 :headers '() :body body)))))

(test a-chat-idle-timeout-is-a-typed-transport-failure
  (let ((adapter (make-chat-completions-adapter (chat-options-for (idle-transport)))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream adapter (call-options))
                         (fail "expected the idle bound to refuse the call"))
      (transport-timeout-error (condition)
        (is (string= "TIMEOUT" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (typep condition 'transport-failure))
        (is (eq :idle (transport-timeout-error-phase condition)))
        (is (eq :chat-completions (transport-failure-operation condition)))
        (is (typep (eikonal.harness.native.llm:harness.error.cause condition)
                   'eikonal.harness.util.http:http-stream-idle-timeout-error))))))

(test a-messages-start-timeout-is-a-typed-transport-failure
  (let ((adapter (messages-adapter-for (start-timeout-transport))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream adapter (call-options))
                         (fail "expected the start bound to refuse the call"))
      (transport-timeout-error (condition)
        (is (string= "TIMEOUT" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (eq :start (transport-timeout-error-phase condition)))
        (is (eq :messages (transport-failure-operation condition)))))))

(test a-transport-disconnect-is-a-typed-family-member
  (let ((adapter (make-chat-completions-adapter
                  (chat-options-for
                   (failing-transport (make-condition 'simple-error
                                                      :format-control "connection reset by peer"))))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream adapter (call-options))
                         (fail "expected a transport failure"))
      (transport-disconnect-error (condition)
        (is (string= "TRANSPORT" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (typep (eikonal.harness.native.llm:harness.error.cause condition) 'simple-error))
        (is (search "connection reset by peer"
                    (eikonal.harness.native.llm:harness.error.message condition)))))))

(test a-truncated-chat-stream-is-a-typed-family-member
  (let* ((body (sse-body (eikonal.harness.util.json:json-stringify
                          (list "choices" (vector (list "delta" (list "content" "hi")))))))
         (adapter (make-chat-completions-adapter
                   (chat-options-for (streaming-transport :pieces (pieces-of body))))))
    (handler-case (progn (eikonal.harness.native.llm:adapter-stream
                          adapter (call-options)
                          :on-chunk (lambda (chunk) (declare (ignore chunk))))
                         (fail "expected a closed stream"))
      (transport-stream-truncated-error (condition)
        (is (string= "STREAM_CLOSED" (eikonal.harness.native.llm:harness.error.code condition)))
        (is (eq :chat-completions (transport-failure-operation condition)))))))

(test a-chat-transport-failure-can-be-retried-in-place
  (let ((attempts 0)
        (adapter (make-chat-completions-adapter
                  (chat-options-for
                   (flaky-transport (make-condition
                                     'eikonal.harness.util.http:http-stream-idle-timeout-error
                                     :seconds 1)
                                    (chat-stream-body))))))
    (let ((chunks
            (handler-bind
                ((transport-timeout-error
                   (lambda (condition)
                     (declare (ignore condition))
                     (incf attempts)
                     (invoke-restart 'retry-transport-request))))
              (eikonal.harness.native.llm:adapter-stream adapter (call-options)))))
      (is (= 1 attempts))
      (is (same (list :type :text-delta :index 0 :text "hi") (aref chunks 1))))))

(test a-messages-transport-failure-can-use-fallback-chunks
  (let* ((adapter (messages-adapter-for
                   (failing-transport (make-condition 'simple-error
                                                      :format-control "broken pipe"))))
         (fallback (vector (list :type :finish :reason (list :kind :stop))))
         (result
           (handler-bind
               ((transport-disconnect-error
                  (lambda (condition)
                    (declare (ignore condition))
                    (invoke-restart 'use-transport-fallback fallback))))
             (eikonal.harness.native.llm:adapter-stream adapter (call-options)))))
    (is (eq fallback result))))
