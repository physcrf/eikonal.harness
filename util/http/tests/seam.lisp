;;;; seam.lisp --- the transport against the consumer it exists for
;;;;
;;;; Every other test in this system drives HTTP-REQUEST directly, so the shape
;;;; they assert is the one this port documented.  What they cannot say is that
;;;; the documented shape is the shape the reader reads: the two sides were
;;;; written apart, and a disagreement between them — a header sent as a flat
;;;; plist where an alist is read, a body left as octets where text is read —
;;;; would leave both suites green and every real call broken.
;;;;
;;;; So this file drives the consumer.  LLM-DEEPSEEK's chat-completions adapter
;;;; is built over HTTP-REQUEST, pointed at the mock server, and asked for a
;;;; stream; the canned SSE text the server writes has to come back out as
;;;; chunks, and the octets the adapter serialized have to arrive at the server
;;;; as that same JSON.  It is one call through every layer the transport sits
;;;; between.
;;;;
;;;; The system dependency points upward, at the consumer, which no other test
;;;; system here does.  That is the point of the file: a conformance test has to
;;;; name what it conforms to, and the transport's whole reason to exist is that
;;;; seam.  Only this system's TEST operation depends on the adapter; the
;;;; transport itself knows nothing of a model, a message, or a file.

(in-package #:eikonal.harness.util.http/tests)

(in-suite http-suite)

(defun seam-store ()
  "The upload store one real call needs, over a scratch index.

A text-only request uploads nothing, so nothing here is ever written; the store
is built because MAKE-DEEPSEEK-ADAPTER builds one, and the scratch path is what
keeps a test from reaching the harness home."
  (eikonal.harness.native.llm-deepseek:make-deepseek-file-store
   :index (eikonal.harness.native.llm-deepseek:make-deepseek-upload-index
           :path (namestring
                  (merge-pathnames
                   (format nil "dsh-http-seam-~a/files-v3.json" (gensym))
                   (uiop:temporary-directory))))
   :now (lambda () 0)
   :fetch #'http-request))

(defun seam-options (base-url)
  "The plugin's resolution hooks, as the chat-completions adapter reads them.

Only BASE-URL and the transport are this test's own; the rest answer the
constants the adapter needs to reach the point where it makes a request."
  (list :options (lambda ()
                   (eikonal.harness.native.llm-deepseek:resolve-adapter-options
                    (list :protocol :chat-completions :base-url base-url) nil))
        :resolve-api-key (lambda (connection) (declare (ignore connection)) "k")
        :resolve-user-id (lambda () "user-1")
        :resolve-files #'seam-store
        :prepare-extensions (lambda (request)
                              (declare (ignore request))
                              (list :fields '() :accept (lambda () nil)))
        :fetch #'http-request))

(defun chat-sse-body ()
  "One chat-completions stream, framed, as the bytes a provider would write."
  (with-output-to-string (out)
    (dolist (payload '("{\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}"
                      "{\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":2}}"
                      "[DONE]"))
      (format out "data: ~a~c~c" payload #\Newline #\Newline))))

(defun one-call ()
  "The options one user message makes, as the adapter reads them."
  (list :provider "deepseek-official" :model "deepseek-flash"
        :messages (vector (list :id "m1" :role :user
                                :content #((:type :text :text "hi"))))
        :session-id "s1"))

(test the-transport-carries-one-real-call
  ;; The canned stream, a real socket, and the adapter's own translation: a
  ;; mismatch anywhere between the two seams shows up as no chunks, a wrong
  ;; chunk, or a request that never left.
  (with-mock-server (server (reply 200 '(("content-type" . "text/event-stream"))
                                      (chat-sse-body)))
    (let* ((adapter (eikonal.harness.native.llm-deepseek:make-deepseek-adapter
                     (seam-options (mock-server-url server))))
           (chunks (eikonal.harness.native.llm:adapter-stream adapter (one-call))))
      (is (null (mock-server-errors server)) "the server answered without failing")
      (is (< 1 (length chunks)) "the stream produced chunks")
      (is (equal (list :type :text-delta :index 0 :text "hi") (aref chunks 1)))
      (is (eq :finish (eikonal.harness.native.llm:stream-chunk-type
                       (aref chunks (1- (length chunks)))))))
    (let* ((received (first (mock-server-requests server)))
           (headers (getf received :headers)))
      (is (= 1 (length (mock-server-requests server)))
          "one request reached the server")
      (is (string= "POST" (getf received :method)))
      (is (string= "/chat/completions" (getf received :target)))
      (is (string= "Bearer k"
                   (cdr (assoc "authorization" headers :test #'string-equal))))
      ;; The octets the adapter serialized arrive as the JSON they were, which
      ;; is the half of the seam the fake transport can only assume.
      (is (search "deepseek-flash" (octets-as-text (getf received :body))))
      (is (search "\"hi\"" (octets-as-text (getf received :body)))))))
