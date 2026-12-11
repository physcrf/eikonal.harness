;;;; wire.lisp --- serializing requests and translating streams, both protocols

(in-package #:eikonal.harness.native.llm-deepseek/tests)

(in-suite deepseek-suite)

(defun message (role content)
  "One harness message with the two members the serializers read."
  (list :id "m1" :role role :content content))

(defun assistant-with-source (content &key (model "deepseek-flash") replay-state)
  (append (message :assistant content)
          (list :source (list* :kind :model :provider "deepseek-official" :model model
                               (when replay-state (list :replay-state replay-state))))))

(defun chat-options (&key (messages #()) system tools temperature max-tokens stop
                            reasoning-effort purpose (model "deepseek-flash"))
  (append (list :provider "deepseek-official" :model model :messages messages)
          (when system (list :system system))
          (when tools (list :tools tools))
          (when temperature (list :temperature temperature))
          (when max-tokens (list :max-tokens max-tokens))
          (when stop (list :stop stop))
          (when reasoning-effort (list :reasoning-effort reasoning-effort))
          (when purpose (list :purpose purpose))))

(defun field (object name) (eikonal.harness.util.json:json-object-field object name))

;;; ---------------------------------------------------------------------------
;;; Chat completions: serialization
;;; ---------------------------------------------------------------------------

(test chat-serializes-a-text-conversation
  (let ((request (serialize-request
                  (chat-options :system "be brief"
                                :messages (vector (message :user #((:type :text :text "hi")))
                                                  (message :assistant #((:type :text :text "hello")))))
                  '())))
    (is (string= "deepseek-flash" (field request "model")))
    (is (eq t (field request "stream")))
    (is (eq t (field (field request "stream_options") "include_usage")))
    (let ((messages (field request "messages")))
      (is (= 3 (length messages)))
      (is (string= "system" (field (aref messages 0) "role")))
      (is (string= "be brief" (field (aref messages 0) "content")))
      (is (string= "user" (field (aref messages 1) "role")))
      ;; A text-only user message keeps the compact string wire form.
      (is (string= "hi" (field (aref messages 1) "content")))
      (is (string= "hello" (field (aref messages 2) "content"))))))

(test chat-native-tool-messages-are-standalone-tool-turns
  (let* ((request (serialize-request
                   (chat-options
                    :messages
                    (vector (list :id "m1" :role :tool
                                  :content #((:type :tool-result
                                              :tool-call-id "c1"
                                              :content #((:type :text :text "out")))))))
                   '()))
         (messages (field request "messages")))
    (is (= 1 (length messages)))
    (is (string= "tool" (field (aref messages 0) "role")))
    (is (string= "c1" (field (aref messages 0) "tool_call_id")))
    (is (string= "out" (field (aref messages 0) "content")))))

(test chat-tool-results-become-their-own-messages
  (let* ((request (serialize-request
                   (chat-options :messages (vector (message :user #((:type :text :text "hi")
                                                                    (:type :tool-result
                                                                     :tool-call-id "c1"
                                                                     :content #((:type :text :text "out")))))))
                   '()))
         (messages (field request "messages")))
    (is (= 2 (length messages)))
    (is (string= "user" (field (aref messages 0) "role")))
    (is (string= "tool" (field (aref messages 1) "role")))
    (is (string= "c1" (field (aref messages 1) "tool_call_id")))
    (is (string= "out" (field (aref messages 1) "content")))))

(test chat-empty-tool-output-still-has-content
  (let* ((request (serialize-request
                   (chat-options :messages (vector (message :user #((:type :tool-result
                                                                        :tool-call-id "c1"
                                                                        :content #())))))
                   '()))
         (messages (field request "messages")))
    ;; A user message with no text and only tool results contributes no user
    ;; entry, which is what the original's condition does.
    (is (= 1 (length messages)))
    (is (string= "(no output)" (field (aref messages 0) "content")))))

(test chat-nested-tool-result-parts-keep-their-order
  ;; A tool-result block spliced into a block list contributes its own content
  ;; parts in place, so their order is the order the provider reads.
  (let ((parts (eikonal.harness.native.llm-deepseek::%content-parts
                (vector (list :type :tool-result
                              :tool-call-id "c1"
                              :content (vector (list :type :text :text "A")
                                               (list :type :text :text "B")
                                               (list :type :text :text "C"))))
                nil (message :user #()) (cons 0 nil))))
    ;; One text part is the wire plist ("type" "text" "text" <the text>).
    (is (equal (mapcar #'fourth parts) '("A" "B" "C")))))

(test chat-assistant-carries-reasoning-and-tool-calls
  (let* ((request (serialize-request
                   (chat-options :messages
                                 (vector (assistant-with-source
                                          #((:type :reasoning :text "think")
                                            (:type :text :text "say")
                                            (:type :tool-call :id "c1" :name "read"
                                              :arguments "{}")))))
                   '()))
         (assistant (aref (field request "messages") 0)))
    ;; Text-less turns send "" and never null; here the text is stated.
    (is (string= "say" (field assistant "content")))
    ;; CoT passback is present on every reasoning-carrying turn.
    (is (string= "think" (field assistant "reasoning_content")))
    (let ((call (aref (field assistant "tool_calls") 0)))
      (is (string= "c1" (field call "id")))
      (is (string= "function" (field call "type")))
      (is (string= "read" (field (field call "function") "name")))
      (is (string= "{}" (field (field call "function") "arguments"))))))

(test chat-thinking-resolution
  (flet ((thinking (options)
           (field (serialize-request options '()) "thinking")))
    (is (null (thinking (chat-options :messages #()))))
    (is (string= "enabled" (field (thinking (chat-options :messages #()
                                                          :reasoning-effort "high"))
                                  "type")))
    (is (string= "high" (field (serialize-request
                                (chat-options :messages #() :reasoning-effort "high") '())
                               "reasoning_effort")))
    ;; `off` means thinking is disabled rather than an effort on the wire.
    (is (string= "disabled" (field (thinking (chat-options :messages #()
                                                           :reasoning-effort "off"))
                                   "type")))
    (is (null (field (serialize-request (chat-options :messages #()
                                                      :reasoning-effort "off") '())
                     "reasoning_effort")))
    ;; A session title never thinks, whether the purpose is the producer's wire
    ;; string or the adapter-caller keyword.
    (is (string= "disabled" (field (thinking (chat-options :messages #()
                                                           :purpose :session-title))
                                   "type")))
    (is (string= "disabled" (field (thinking (chat-options :messages #()
                                                           :purpose "session-title"))
                                   "type")))))

(test chat-refuses-an-unsupported-effort
  (is (string= "UNSUPPORTED_REASONING_EFFORT"
               (condition-code (lambda () (serialize-request
                                           (chat-options :messages #()
                                                         :reasoning-effort "medium")
                                           '())))))
  ;; A deployment with thinking disabled refuses an enabled effort.
  (is (string= "UNSUPPORTED_REASONING_EFFORT"
               (condition-code (lambda () (serialize-request
                                           (chat-options :messages #()
                                                         :reasoning-effort "high")
                                           (list :thinking :disabled)))))))

(test chat-optional-request-fields-are-omitted
  (let ((request (serialize-request (chat-options :messages #()) '())))
    (is (null (field request "temperature")))
    (is (null (field request "max_tokens")))
    (is (null (field request "stop")))
    (is (null (field request "tools"))))
  (let ((request (serialize-request
                  (chat-options :messages #() :temperature 0 :max-tokens 10
                                :stop #("x")
                                :tools (vector (list :name "read" :description "d"
                                                     :parameters eikonal.harness.util.json:+empty-object+)))
                  '())))
    ;; A temperature of zero is stated rather than omitted.
    (is (= 0 (field request "temperature")))
    (is (= 10 (field request "max_tokens")))
    (is (same #("x") (field request "stop")))
    (let ((tool (aref (field request "tools") 0)))
      (is (string= "function" (field tool "type")))
      (is (eq eikonal.harness.util.json:+empty-object+ (field (field tool "function") "parameters"))))))

(test chat-refuses-image-content-on-the-text-path
  (is (string= "UNSUPPORTED_CONTENT"
               (condition-code (lambda () (serialize-request
                                           (chat-options :messages
                                                         (vector (message :user
                                                                          (vector (list :type :image
                                                                                        :attachment (image-ref))))))
                                           '()))))))

;;; ---------------------------------------------------------------------------
;;; Chat completions: images
;;; ---------------------------------------------------------------------------

(defun image-options (&key (kind :base64) request-images (resolve-file-id nil)
                           (max-bytes 1000000) (max-images 600) (byte-quantum 1000)
                           (count-quantum 20))
  (image-serialization-options (if resolve-file-id
                                   (list :kind :file :resolve-file-id resolve-file-id)
                                   (list :kind kind))
                               request-images
                               :max-request-image-bytes max-bytes
                               :max-images-per-request max-images
                               :byte-quantum byte-quantum
                               :count-quantum count-quantum))

(defun prepared-images (&key (bytes 4))
  (let ((table (make-hash-table :test 'equal)))
    (setf (gethash +attachment-a+ table) (request-version :bytes bytes))
    table))

(defun image-user-message ()
  (message :user (vector (list :type :text :text "look")
                         (list :type :image :attachment (image-ref)))))

(test chat-inline-image-parts
  (let* ((request (serialize-request-with-images
                   (chat-options :messages (vector (image-user-message)))
                   (image-options :kind :base64 :request-images (prepared-images))
                   '()))
         (parts (field (aref (field request "messages") 0) "content")))
    (is (vectorp parts))
    (is (string= "look" (field (aref parts 0) "text")))
    (is (search "request preview 100x100" (field (aref parts 1) "text")))
    (is (string= "image_url" (field (aref parts 2) "type")))
    (is (search "data:image/png;base64," (field (field (aref parts 2) "image_url") "url")))))

(test chat-file-image-parts
  (let* ((request (serialize-request-with-images
                   (chat-options :messages (vector (image-user-message)))
                   (image-options :request-images (prepared-images)
                                  :resolve-file-id (lambda (version block location)
                                                     (declare (ignore version block location))
                                                     "file-1"))
                   '()))
         (parts (field (aref (field request "messages") 0) "content")))
    (is (string= "file" (field (aref parts 2) "type")))
    (is (string= "file-1" (field (aref parts 2) "file_id")))))

(test chat-tool-result-images-follow-their-tool-message
  (let* ((request (serialize-request-with-images
                   (chat-options :messages
                                 (vector (message :user
                                                  (vector (list :type :tool-result
                                                                :tool-call-id "c1"
                                                                :content (vector (list :type :image
                                                                                       :attachment (image-ref))))))))
                   (image-options :kind :base64 :request-images (prepared-images))
                   '()))
         (messages (field request "messages")))
    ;; The tool message stays string-only and the images ride in a user message
    ;; after it, which is what the provider accepts.
    (is (= 2 (length messages)))
    (is (string= "tool" (field (aref messages 0) "role")))
    ;; The image's handle is a text part, so it stays on the tool message and
    ;; only the bytes move to the user message that follows.
    (is (search "request preview 100x100" (field (aref messages 0) "content")))
    (is (string= "user" (field (aref messages 1) "role")))
    (is (search "Attached image(s) from tool result:"
                (field (aref (field (aref messages 1) "content") 0) "text")))
    (is (string= "image_url" (field (aref (field (aref messages 1) "content") 1) "type")))))

(test chat-refuses-images-outside-a-user-message
  (is (string= "UNSUPPORTED_CONTENT"
               (condition-code
                (lambda ()
                  (serialize-request-with-images
                   (chat-options :messages
                                 (vector (assistant-with-source
                                          (vector (list :type :image :attachment (image-ref))))))
                   (image-options :kind :base64 :request-images (prepared-images))
                   '()))))))

(test chat-refuses-images-that-do-not-fit
  ;; A route names how many more oldest occurrences have to be offloaded rather
  ;; than offloading them itself.
  (let ((condition (handler-case
                       (progn (serialize-request-with-images
                               (chat-options :messages (vector (image-user-message)))
                               (image-options :kind :base64 :request-images (prepared-images)
                                              :max-bytes 1 :byte-quantum 1)
                               '())
                              nil)
                     (eikonal.harness.native.llm:llm-error (condition) condition))))
    (is (string= eikonal.harness.native.llm:+image-offload-required-code+
                 (eikonal.harness.native.llm:harness.error.code condition)))
    (is (plusp (getf (eikonal.harness.native.llm:llm-error-failure condition) :offload-images)))))

(test chat-refuses-an-unprepared-image
  (is (string= "INVALID_REQUEST"
               (condition-code
                (lambda ()
                  (serialize-request-with-images
                   (chat-options :messages (vector (image-user-message)))
                   (image-options :kind :base64
                                  :request-images (make-hash-table :test 'equal))
                   '()))))))

;;; ---------------------------------------------------------------------------
;;; Chat completions: translation
;;; ---------------------------------------------------------------------------

(defun sse (&rest payloads)
  (coerce payloads 'vector))

(defun chunk-json (delta &key finish usage)
  (eikonal.harness.util.json:json-stringify
   (list "choices" (vector (list* "delta" (eikonal.harness.util.json:json-parse delta)
                                  (when finish (list "finish_reason" finish))))
         "usage" (when usage (eikonal.harness.util.json:json-parse usage)))))

(test chat-translates-a-text-stream
  (let ((chunks (chat-translate
                 (sse (chunk-json "{\"content\":\"he\"}")
                      (chunk-json "{\"content\":\"llo\"}" :finish "stop")
                      +done+))))
    (is (same (list :type :block-start :index 0 :block-type :text) (aref chunks 0)))
    (is (same (list :type :text-delta :index 0 :text "he") (aref chunks 1)))
    (is (same (list :type :text-delta :index 0 :text "llo") (aref chunks 2)))
    (is (same (list :type :block-end :index 0
                    :block (list :type :text :text "hello"))
              (aref chunks 3)))
    (is (same (list :type :finish :reason (list :kind :stop)) (aref chunks 4)))))

(test chat-defers-the-finish-reason-and-usage-to-the-sentinel
  (let ((chunks (chat-translate
                 (sse (chunk-json "{\"content\":\"a\"}" :finish "tool_calls"
                                  :usage "{\"prompt_tokens\":10,\"completion_tokens\":5}")
                      +done+))))
    ;; Nothing follows the terminal finish, and both facts arrive just before it.
    (is (eq :usage (eikonal.harness.native.llm:stream-chunk-type (aref chunks (- (length chunks) 2)))))
    (is (same (list :type :finish :reason (list :kind :tool-calls))
              (aref chunks (1- (length chunks)))))
    (let ((usage (eikonal.harness.native.llm:stream-chunk-usage (aref chunks (- (length chunks) 2)))))
      (is (= 10 (eikonal.harness.native.llm:token-usage-input-tokens usage)))
      (is (= 5 (eikonal.harness.native.llm:token-usage-output-tokens usage)))
      (is (= 15 (eikonal.harness.native.llm:token-usage-total-tokens usage))))))

(test chat-empty-initial-reasoning-does-not-open-a-block
  ;; The first chunk of a thinking stream carries an empty string.
  (let ((chunks (chat-translate (sse (chunk-json "{\"reasoning_content\":\"\"}")
                                     (chunk-json "{\"reasoning_content\":\"think\"}"
                                                 :finish "stop")
                                     +done+))))
    (is (same (list :type :block-start :index 0 :block-type :reasoning) (aref chunks 0)))
    (is (same (list :type :reasoning-delta :index 0 :text "think") (aref chunks 1)))))

(test chat-tool-call-identity-is-accepted-once
  ;; A continuation delta that repeats the identity empty means unchanged.
  (let ((chunks (chat-translate
                 (sse (chunk-json "{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"read\",\"arguments\":\"{\"}}]}")
                      (chunk-json "{\"tool_calls\":[{\"index\":0,\"id\":\"\",\"function\":{\"name\":\"\",\"arguments\":\"}\"}}]}" :finish "tool_calls")
                      +done+))))
    (is (same (list :type :tool-call-delta :index 0 :id "c1" :name "read"
                    :arguments-delta "{")
              (aref chunks 1)))
    (is (same (list :type :tool-call-delta :index 0 :id "c1" :name "read"
                    :arguments-delta "}")
              (aref chunks 2)))
    (is (same (list :type :block-end :index 0
                    :block (list :type :tool-call :id "c1" :name "read" :arguments "{}"))
              (aref chunks 3)))))

(test chat-degenerate-completion-is-an-error-finish
  (let ((chunks (chat-translate (sse +done+))))
    (is (= 1 (length chunks)))
    (is (eq :error (eikonal.harness.native.llm:finish-reason-kind (eikonal.harness.native.llm:stream-chunk-reason
                                                    (aref chunks 0)))))
    (is (string= eikonal.harness.native.llm:+empty-response-code+
                 (eikonal.harness.native.llm:llm-failure-code
                  (eikonal.harness.native.llm:finish-reason-failure
                   (eikonal.harness.native.llm:stream-chunk-reason (aref chunks 0))))))))

(test chat-stream-failures
  (is (string= "STREAM_CLOSED"
               (condition-code (lambda () (chat-translate (sse (chunk-json "{\"content\":\"a\"}")))))))
  (is (string= "MALFORMED_RESPONSE"
               (condition-code (lambda () (chat-translate (sse "not json" +done+)))))))

(test chat-finish-reason-vocabulary
  (is (same (list :kind :stop) (map-finish-reason "stop")))
  (is (same (list :kind :tool-calls) (map-finish-reason "tool_calls")))
  (is (same (list :kind :max-tokens) (map-finish-reason "length")))
  (let ((reason (map-finish-reason "content_filter")))
    (is (eq :error (getf reason :kind)))
    (is (string= "CONTENT_FILTER" (getf (getf reason :failure) :code)))))

(test chat-usage-subtracts-cache-reads
  ;; `prompt_tokens` INCLUDES cache hits, and the harness convention is disjoint
  ;; counts.
  (let ((usage (map-usage (eikonal.harness.util.json:json-parse
                           "{\"prompt_tokens\":10,\"completion_tokens\":5,\"prompt_cache_hit_tokens\":4}"))))
    (is (= 6 (eikonal.harness.native.llm:token-usage-input-tokens usage)))
    (is (= 4 (eikonal.harness.native.llm:token-usage-cache-read-tokens usage)))
    (is (= 15 (eikonal.harness.native.llm:token-usage-total-tokens usage))))
  ;; A stated total that disagrees with the counters suppresses the exact total.
  (let ((usage (map-usage (eikonal.harness.util.json:json-parse
                           "{\"prompt_tokens\":10,\"completion_tokens\":5,\"total_tokens\":99}"))))
    (is (null (eikonal.harness.native.llm:token-usage-total-tokens usage))))
  ;; A missing counter has no usable answer, so it is malformed rather than NaN.
  (is (string= "MALFORMED_RESPONSE"
               (condition-code (lambda () (map-usage (eikonal.harness.util.json:json-parse "{}")))))))

;;; ---------------------------------------------------------------------------
;;; Messages: serialization
;;; ---------------------------------------------------------------------------

(defun messages-options (&key (messages #()) system tools temperature stop
                                reasoning-effort purpose (model "deepseek-flash"))
  (append (list :provider "deepseek-official" :model model :messages messages)
          (when system (list :system system))
          (when tools (list :tools tools))
          (when temperature (list :temperature temperature))
          (when stop (list :stop stop))
          (when reasoning-effort (list :reasoning-effort reasoning-effort))
          (when purpose (list :purpose purpose))))

(defun messages-of (history &key (connection (resolve-default)) (images nil) file-ids)
  "One serialized Messages request over HISTORY with no access resolution."
  (messages-serialize (messages-options :messages history)
                      connection
                      history
                      (or images (make-hash-table :test 'equal))
                      (lambda (ref) (declare (ignore ref)) nil)
                      nil
                      file-ids))

(test messages-serialize-a-conversation
  (let* ((connection (resolve-default))
         (request (messages-serialize
                   (messages-options :system "be brief"
                                     :messages (vector (message :user #((:type :text :text "hi")))
                                                       (message :assistant #((:type :text :text "hello")))))
                   connection
                   (vector (message :user #((:type :text :text "hi")))
                           (message :assistant #((:type :text :text "hello"))))
                   (make-hash-table :test 'equal)
                   (lambda (ref) (declare (ignore ref)) nil))))
    (is (eq t (field request "stream")))
    (is (string= "be brief" (field request "system")))
    (is (string= "enabled" (field (field request "thinking") "type")))
    ;; The default effort is stated, because Messages has no provider default.
    (is (string= "high" (field (field request "output_config") "effort")))
    (is (= +default-max-tokens+ (field request "max_tokens")))
    (let ((messages (field request "messages")))
      (is (= 2 (length messages)))
      (is (string= "user" (field (aref messages 0) "role")))
      (is (string= "text" (field (aref (field (aref messages 0) "content") 0) "type"))))))

(test messages-image-roles-allow-user-and-tool
  ;; The API allows images in user content and tool results.  A native V4 tool
  ;; message is the tool-result shape and serializes into a user turn, so it must
  ;; pass the pre-serialization role check; assistant/system images stay refused.
  (is (eikonal.harness.native.llm-deepseek::%image-role-supported-p :user))
  (is (eikonal.harness.native.llm-deepseek::%image-role-supported-p :tool))
  (is (not (eikonal.harness.native.llm-deepseek::%image-role-supported-p :assistant)))
  (is (not (eikonal.harness.native.llm-deepseek::%image-role-supported-p :system))))

(test messages-native-tool-messages-are-user-turns
  ;; A native V4 tool message carries tool_result blocks, which this protocol
  ;; sends inside a user turn.
  (let* ((connection (resolve-default))
         (call #((:type :tool-call :id "c1" :name "read" :arguments "{}")))
         (tool (list :id "m2" :role :tool
                     :content #((:type :tool-result :tool-call-id "c1"
                                  :content #((:type :text :text "out"))))))
         (history (vector (message :assistant call) tool))
         (request (messages-serialize (messages-options :messages history)
                                      connection history
                                      (make-hash-table :test 'equal)
                                      (lambda (ref) (declare (ignore ref)) nil))))
    (let ((messages (field request "messages")))
      (is (= 2 (length messages)))
      (is (string= "user" (field (aref messages 1) "role")))
      (is (string= "tool_result"
                   (field (aref (field (aref messages 1) "content") 0) "type"))))))

(test messages-native-v4-tool-role-messages-are-tool-results
  ;; A native V4 tool message states the call on the message itself and carries
  ;; the result blocks directly, not a released-v3 `tool-result' wrapper.  Two
  ;; consecutive tool messages merge into one user turn carrying both results.
  (let* ((connection (resolve-default))
         (call #((:type :tool-call :id "c1" :name "read" :arguments "{}")
                  (:type :tool-call :id "c2" :name "read" :arguments "{\"p\":1}")))
         (tool1 (list :id "m2" :role :tool :tool-call-id "c1"
                      :content #((:type :text :text "one"))
                      :source (list :kind :tool :call-id "c1")))
         (tool2 (list :id "m3" :role :tool :tool-call-id "c2"
                      :content #((:type :text :text "two"))
                      :source (list :kind :tool :call-id "c2")))
         (notice (list :id "m4" :role :user
                       :content #((:type :text :text "The working directory changed."))
                       :source (list :kind :working-directory)))
         (history (vector (message :assistant call) tool1 tool2 notice))
         (request (messages-serialize (messages-options :messages history)
                                      connection history
                                      (make-hash-table :test 'equal)
                                      (lambda (ref) (declare (ignore ref)) nil))))
    (let* ((messages (field request "messages"))
           (blocks (field (aref messages 1) "content")))
      (is (= 2 (length messages)))
      (is (string= "user" (field (aref messages 1) "role")))
      (is (string= "tool_result" (field (aref blocks 0) "type")))
      (is (string= "c1" (field (aref blocks 0) "tool_use_id")))
      (is (string= "one"
                   (field (aref (field (aref blocks 0) "content") 0) "text")))
      (is (string= "tool_result" (field (aref blocks 1) "type")))
      (is (string= "c2" (field (aref blocks 1) "tool_use_id")))
      (is (string= "two"
                   (field (aref (field (aref blocks 1) "content") 0) "text")))
      ;; The user notice after the results rides the same user turn, behind them.
      (is (= 3 (length blocks)))
      (is (string= "text" (field (aref blocks 2) "type")))
      (is (string= "The working directory changed."
                   (field (aref blocks 2) "text"))))))

(test messages-in-history-system-updates
  ;; A route that reads system prompts in history keeps a later update as a
  ;; message after the turn that preceded it.
  (let* ((connection (resolve-default))
         (history (vector (message :user #((:type :text :text "hi")))
                          (message :system #((:type :text :text "new rules")))
                          (message :assistant #((:type :text :text "ok")))))
         (request (messages-serialize (messages-options :messages history)
                                      connection history
                                      (make-hash-table :test 'equal)
                                      (lambda (ref) (declare (ignore ref)) nil))))
    (let ((messages (field request "messages")))
      (is (= 3 (length messages)))
      (is (string= "system" (field (aref messages 1) "role")))
      (is (string= "new rules" (field (aref (field (aref messages 1) "content") 0) "text"))))
    ;; The leading system prompt still travels as a top-level field.
    (is (null (field request "system")))))

(test messages-tool-pairing
  (let* ((connection (resolve-default))
         (call #((:type :tool-call :id "c1" :name "read" :arguments "{\"p\":1}")))
         (result #((:type :tool-result :tool-call-id "c1"
                          :content #((:type :text :text "out"))))))
    ;; A matched pair is accepted, and the tool result is moved ahead of the
    ;; user turn's other blocks.
    (let* ((history (vector (message :assistant call) (message :user result)))
           (request (messages-serialize (messages-options :messages history) connection history
                                        (make-hash-table :test 'equal)
                                        (lambda (ref) (declare (ignore ref)) nil)))
           (blocks (field (aref (field request "messages") 1) "content")))
      (is (string= "tool_result" (field (aref blocks 0) "type")))
      (is (string= "{\"p\":1}"
                   (eikonal.harness.util.json:json-stringify
                    (field (aref (field (aref (field request "messages") 0) "content") 0)
                           "input")))))
    ;; An unanswered call is closed with an error result.  An interrupted run can
    ;; leave one in the middle of the history, where refusing the request would
    ;; make every later turn fail; the provider still needs the pairing.
    (let* ((history (vector (message :assistant call)
                            (message :user #((:type :text :text "next")))))
           (request (messages-serialize (messages-options :messages history) connection history
                                        (make-hash-table :test 'equal)
                                        (lambda (ref) (declare (ignore ref)) nil)))
           (blocks (field (aref (field request "messages") 1) "content")))
      (is (= 2 (length blocks)))
      (is (string= "tool_result" (field (aref blocks 0) "type")))
      (is (string= "c1" (field (aref blocks 0) "tool_use_id")))
      (is (eq t (field (aref blocks 0) "is_error")))
      (is (string= "next" (field (aref blocks 1) "text"))))
    ;; A history that ends on the call grows a user turn to answer it.
    (let* ((history (vector (message :assistant call)))
           (request (messages-serialize (messages-options :messages history) connection history
                                        (make-hash-table :test 'equal)
                                        (lambda (ref) (declare (ignore ref)) nil)))
           (messages (field request "messages"))
           (blocks (field (aref messages (1- (length messages))) "content")))
      (is (= 2 (length messages)))
      (is (string= "user" (field (aref messages 1) "role")))
      (is (string= "tool_result" (field (aref blocks 0) "type")))
      (is (string= "c1" (field (aref blocks 0) "tool_use_id"))))
    ;; A result with no call is refused too.
    (let ((history (vector (message :user result))))
      (is (string= "INVALID_REQUEST"
                   (condition-code (lambda () (messages-serialize
                                               (messages-options :messages history) connection history
                                               (make-hash-table :test 'equal)
                                               (lambda (ref) (declare (ignore ref)) nil)))))))))

(test messages-tool-input-is-an-object
  ;; A truncated or non-object argument string becomes the empty object, because
  ;; Messages cannot represent it and the durable content stays unchanged.
  (let* ((connection (resolve-default))
         (history (vector (message :assistant
                                   #((:type :tool-call :id "c1" :name "read"
                                            :arguments "{\"p\":")))
                          (message :user #((:type :tool-result :tool-call-id "c1"
                                                  :content #())))))
         (request (messages-serialize (messages-options :messages history) connection history
                                      (make-hash-table :test 'equal)
                                      (lambda (ref) (declare (ignore ref)) nil)))
         (block (aref (field (aref (field request "messages") 0) "content") 0)))
    (is (eq eikonal.harness.util.json:+empty-object+ (field block "input")))))

(test messages-effort-resolution
  (flet ((effort (options)
           (field (messages-serialize options (resolve-default) #()
                                      (make-hash-table :test 'equal)
                                      (lambda (ref) (declare (ignore ref)) nil))
                  "output_config")))
    (is (null (effort (messages-options :reasoning-effort "off")))
        "off disables thinking rather than stating an effort")
    (is (string= "low" (field (effort (messages-options :reasoning-effort "low")) "effort")))
    ;; A session title never thinks, in either spelling.
    (is (null (effort (messages-options :purpose :session-title))))
    (is (null (effort (messages-options :purpose "session-title"))))))

(test messages-refuses-an-unsupported-effort
  (is (string= "UNSUPPORTED_REASONING_EFFORT"
               (condition-code (lambda () (messages-serialize
                                           (messages-options :reasoning-effort "medium")
                                           (resolve-default) #()
                                           (make-hash-table :test 'equal)
                                           (lambda (ref) (declare (ignore ref)) nil)))))))

(test messages-image-input
  (let* ((connection (resolve-default))
         (images (prepared-images))
         (history (vector (message :user (vector (list :type :image :attachment (image-ref))))))
         (request (messages-serialize (messages-options :messages history) connection history
                                      images
                                      (lambda (ref) (declare (ignore ref)) nil)))
         (blocks (field (aref (field request "messages") 0) "content")))
    ;; An image contributes its handle text first and then its own bytes.
    (is (string= "text" (field (aref blocks 0) "type")))
    (is (search "request preview 100x100" (field (aref blocks 0) "text")))
    (is (string= "image" (field (aref blocks 1) "type")))
    (is (string= "base64" (field (field (aref blocks 1) "source") "type")))))

(test messages-file-reference-input
  (let* ((connection (resolve-default))
         (images (prepared-images))
         (file-ids (make-hash-table :test 'equal)))
    (setf (gethash +attachment-a+ file-ids) "file-1")
    (let* ((history (vector (message :user (vector (list :type :image
                                                          :attachment (image-ref))))))
           (request (messages-serialize (messages-options :messages history) connection history
                                        images
                                        (lambda (ref) (declare (ignore ref)) nil)
                                        nil file-ids))
           (blocks (field (aref (field request "messages") 0) "content")))
      (is (string= "file" (field (field (aref blocks 1) "source") "type")))
      (is (string= "file-1" (field (field (aref blocks 1) "source") "file_id"))))))

;;; ---------------------------------------------------------------------------
;;; Messages: translation
;;; ---------------------------------------------------------------------------

(defun event (&rest fields)
  (eikonal.harness.util.json:json-parse
   (eikonal.harness.util.json:json-stringify (apply #'list fields))))

(defun events (&rest items) (coerce items 'vector))

(test messages-translates-a-text-stream
  (let ((chunks (messages-translate
                 (events (event "type" "message_start"
                                "message" (event "usage" (event "input_tokens" 10
                                                                "output_tokens" 0)))
                         (event "type" "content_block_start" "index" 0
                                "content_block" (event "type" "text" "text" ""))
                         (event "type" "content_block_delta" "index" 0
                                "delta" (event "type" "text_delta" "text" "hello"))
                         (event "type" "content_block_stop" "index" 0)
                         (event "type" "message_delta"
                                "delta" (event "stop_reason" "end_turn")
                                "usage" (event "output_tokens" 3))
                         (event "type" "message_stop"))
                 "deepseek-flash")))
    (is (same (list :type :block-start :index 0 :block-type :text) (aref chunks 0)))
    (is (same (list :type :text-delta :index 0 :text "hello") (aref chunks 1)))
    (is (same (list :type :block-end :index 0 :block (list :type :text :text "hello"))
              (aref chunks 2)))
    (is (eq :usage (eikonal.harness.native.llm:stream-chunk-type (aref chunks 3))))
    (is (same (list :kind :stop) (eikonal.harness.native.llm:stream-chunk-reason (aref chunks 4))))
    ;; The replay state is index-aligned metadata in emitted block order.
    (let ((replay (eikonal.harness.native.llm:stream-chunk-replay-state (aref chunks 4))))
      (is (same (list :type :text) (aref (eikonal.harness.native.llm:replay-envelope-blocks replay) 0)))
      (is (string= "deepseek-messages"
                   (getf (eikonal.harness.native.llm:replay-envelope-response replay) :kind))))))

(test messages-tool-use-arguments-come-from-the-json-deltas
  (let ((chunks (messages-translate
                 (events (event "type" "message_start" "message" (event "usage" (event "input_tokens" 0)))
                         (event "type" "content_block_start" "index" 0
                                "content_block" (event "type" "tool_use" "id" "c1"
                                                       "name" "read" "input" eikonal.harness.util.json:+empty-object+))
                         (event "type" "content_block_delta" "index" 0
                                "delta" (event "type" "input_json_delta" "partial_json" "{\"p\""))
                         (event "type" "content_block_delta" "index" 0
                                "delta" (event "type" "input_json_delta" "partial_json" ":1}"))
                         (event "type" "content_block_stop" "index" 0)
                         (event "type" "message_delta" "delta" (event "stop_reason" "tool_use"))
                         (event "type" "message_stop"))
                 "deepseek-flash")))
    (is (same (list :type :tool-call-delta :index 0 :id "c1" :name "read"
                    :arguments-delta "")
              (aref chunks 1)))
    (is (same (list :type :block-end :index 0
                    :block (list :type :tool-call :id "c1" :name "read" :arguments "{\"p\":1}"))
              (aref chunks (- (length chunks) 3))))))

(test messages-signature-deltas-accumulate-into-replay
  (let ((chunks (messages-translate
                 (events (event "type" "message_start" "message" (event "usage" (event "input_tokens" 0)))
                         (event "type" "content_block_start" "index" 0
                                "content_block" (event "type" "thinking" "thinking" "t"))
                         (event "type" "content_block_delta" "index" 0
                                "delta" (event "type" "signature_delta" "signature" "sig"))
                         (event "type" "content_block_stop" "index" 0)
                         (event "type" "message_delta" "delta" (event "stop_reason" "end_turn"))
                         (event "type" "message_stop"))
                 "deepseek-flash")))
    ;; A signature delta yields no chunk, because it is not model-visible.
    (is (eq :block-end (eikonal.harness.native.llm:stream-chunk-type (aref chunks 2))))
    (let ((replay (eikonal.harness.native.llm:stream-chunk-replay-state (aref chunks 4))))
      (is (string= "sig" (replay-block-signature
                          (aref (eikonal.harness.native.llm:replay-envelope-blocks replay) 0)))))))

(test messages-usage-is-cumulative-and-total
  (let* ((chunks (messages-translate
                  (events (event "type" "message_start"
                                 "message" (event "usage" (event "input_tokens" 10
                                                                 "cache_read_input_tokens" 4)))
                         (event "type" "content_block_start" "index" 0
                                "content_block" (event "type" "text" "text" "x"))
                         (event "type" "content_block_stop" "index" 0)
                         (event "type" "message_delta" "delta" (event "stop_reason" "end_turn")
                                "usage" (event "output_tokens" 3))
                         (event "type" "message_stop"))
                 "deepseek-flash"))
        (usage (eikonal.harness.native.llm:stream-chunk-usage (aref chunks (- (length chunks) 2)))))
    (is (= 10 (eikonal.harness.native.llm:token-usage-input-tokens usage)))
    (is (= 4 (eikonal.harness.native.llm:token-usage-cache-read-tokens usage)))
    (is (= 17 (eikonal.harness.native.llm:token-usage-total-tokens usage)))))

(test messages-stream-failures
  (flet ((code (items)
           (condition-code (lambda () (messages-translate (apply #'events items) "m")))))
    ;; A duplicate start, an event before the start, a stop without a reason, and
    ;; a truncated stream are each their own failure.
    (is (string= "MALFORMED_RESPONSE"
                 (code (list (event "type" "message_start" "message" (event "usage" (event "input_tokens" 0)))
                             (event "type" "message_start" "message" (event "usage" (event "input_tokens" 0)))))))
    (is (string= "MALFORMED_RESPONSE"
                 (code (list (event "type" "content_block_stop" "index" 0)))))
    (is (string= "STREAM_CLOSED"
                 (code (list (event "type" "message_start" "message" (event "usage" (event "input_tokens" 0)))))))
    ;; An empty completion is its own code, which is what makes a degenerate
    ;; provider response diagnosable.
    (is (string= "EMPTY_RESPONSE"
                 (code (list (event "type" "message_start" "message" (event "usage" (event "input_tokens" 0)))
                             (event "type" "message_delta" "delta" (event "stop_reason" "end_turn"))
                             (event "type" "message_stop")))))))

;;; ---------------------------------------------------------------------------
;;; Replay metadata
;;; ---------------------------------------------------------------------------

(defun replayed-message (&key (model "deepseek-flash") (source-model "deepseek-flash")
                              blocks (content #((:type :text :text "hello"))))
  (assistant-with-source
   content
   :model source-model
   :replay-state (messages-replay-state model (or blocks (vector (list :type :text))))))

(test replay-round-trips
  (let ((message (replayed-message)))
    (let ((replay (messages-read-replay message "deepseek-flash")))
      (is (same (list :type :text) (aref replay 0))))))

(test replay-degrades-rather-than-failing
  (flet ((degraded (message &optional (model "deepseek-flash"))
           (let ((reason nil))
             (let ((replay (messages-read-replay message model (lambda (text) (setf reason text)))))
               (values replay reason)))))
    ;; A foreign source, a message with no replay state, and a cross-model
    ;; target all answer NIL without a diagnostic.
    (is (null (messages-read-replay (message :assistant #((:type :text :text "x"))) "m")))
    (is (null (nth-value 1 (degraded (assistant-with-source #((:type :text :text "x")))))))
    (is (null (nth-value 0 (degraded (replayed-message) "other-model"))))
    ;; A mismatched block count is degraded with a diagnostic.
    (multiple-value-bind (replay reason)
        (degraded (replayed-message :content #((:type :text :text "a")
                                                (:type :text :text "b"))))
      (is (null replay))
      (is (search "block count mismatch" reason)))
    ;; An unsupported version is degraded too.
    (multiple-value-bind (replay reason)
        (degraded (assistant-with-source #((:type :text :text "x"))
                                         :replay-state (list :response (list :kind "other" :version 1
                                                                             :model "deepseek-flash")
                                                             :blocks (vector (list :type :text)))))
      (is (null replay))
      (is (search "unsupported kind or version" reason)))))

;;; ---------------------------------------------------------------------------
;;; Plugin-contributed fields
;;; ---------------------------------------------------------------------------

(test extensions-merge-into-the-request
  (let ((result (prepare-request-extensions
                 (list "model" "m")
                 '()
                 (lambda (request)
                   (declare (ignore request))
                   (list :fields (list "custom" (list "a" 1))
                         :accept (lambda () nil))))))
    (is (string= "{\"model\":\"m\",\"custom\":{\"a\":1}}" (getf result :payload)))
    (is (null (funcall (getf result :accept))))))

(test extensions-refuse-a-collision
  ;; A field the protocol owns is refused rather than replaced, even when the
  ;; value would be equal.
  (is (string= "REQUEST_EXTENSION"
               (condition-code
                (lambda ()
                  (prepare-request-extensions
                   (list "model" "m")
                   '()
                   (lambda (request)
                     (declare (ignore request))
                     (list :fields (list "model" "m") :accept (lambda () nil)))))))))

(test extensions-wrap-preparation-and-acceptance-failures
  (is (string= "REQUEST_EXTENSION"
               (condition-code
                (lambda ()
                  (prepare-request-extensions
                   (list "model" "m") '()
                   (lambda (request) (declare (ignore request)) (error "boom")))))))
  (let ((result (prepare-request-extensions
                 (list "model" "m") '()
                 (lambda (request)
                   (declare (ignore request))
                   (list :fields '() :accept (lambda () (error "boom")))))))
    (is (string= "REQUEST_EXTENSION"
                 (condition-code (lambda () (funcall (getf result :accept))))))))

(test extensions-receive-the-request-identity
  (let ((seen nil))
    (prepare-request-extensions
     (list "model" "m")
     (list :session-id "s1" :purpose :compaction)
     (lambda (request)
       (setf seen request)
       (list :fields '() :accept (lambda () nil))))
    (is (string= "s1" (eikonal.harness.native.deepseek-llm-api-extensions:api-extension-request-session-id seen)))
    (is (eq :compaction (eikonal.harness.native.deepseek-llm-api-extensions:api-extension-request-purpose seen)))))
