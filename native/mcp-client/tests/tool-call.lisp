;;;; tool-call.lisp --- the result contract of one MCP tool call

(in-package #:eikonal.harness.native.mcp-client/tests)

(in-suite mcp-client-suite)

(defun text-block (text)
  (list "type" "text" "text" text))

(defun call-response (&rest content)
  (list :content (coerce content 'vector)))

(defun tool-error-of (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (mcp-tool-error (condition) (setf caught condition)))
    caught))

;;; ---------------------------------------------------------------------------
;;; The output schema
;;;

(test the-output-schema-requires-what-it-can-guarantee
  (let ((schema (mcp-output-schema nil)))
    (is (equal "object" (eikonal.harness.util.json:json-object-field schema "type")))
    ;; Without a structured schema, only content is required.
    (is (equalp #("content") (eikonal.harness.util.json:json-object-field schema "required")))
    (is (null (eikonal.harness.util.json:json-object-field schema "additionalProperties"))))
  (let ((schema (mcp-output-schema (list "type" "object"))))
    ;; With one, both members are required, and the declared schema is nested as it came.
    (is (equalp #("content" "structuredContent") (eikonal.harness.util.json:json-object-field schema "required")))
    ;; The declared schema is nested as it arrived, so it is read the same way.
    (is (equal "object"
               (eikonal.harness.util.json:json-object-field
                (eikonal.harness.util.json:json-object-field
                 (eikonal.harness.util.json:json-object-field schema "properties") "structuredContent")
                "type")))))

;;; ---------------------------------------------------------------------------
;;; Normal results
;;;

(test a-normal-result-keeps-content-and-structured-output
  (let ((value (mcp-call-result "srv.read" (call-response (text-block "hello")))))
    (is (= 1 (length (getf value :content))))
    ;; No structured content was sent, so none is claimed.
    (is (null (getf value :structured))))
  (let ((value (mcp-call-result "srv.read"
                                (append (call-response (text-block "hi"))
                                        (list :structured-content (list "count" 2))))))
    (is (equal 2 (eikonal.harness.util.json:json-object-field (getf value :structured) "count")))))

(test a-result-whose-content-is-not-an-array-is-refused
  ;; A server that answers with a bare string is broken, and the bridge says which tool.
  (let ((caught (tool-error-of (lambda ()
                                 (mcp-call-result "srv.read" (list :content "hello"))))))
    (is (equal "srv.read" (mcp-tool-error-tool-name caught)))
    (is (search "content must be an array" (mcp-tool-error-message caught)))))

;;; ---------------------------------------------------------------------------
;;; The two refusals
;;;

(test an-error-result-is-raised-with-the-servers-text
  (let ((caught (tool-error-of
                 (lambda ()
                   (mcp-call-result "srv.read"
                                    (append (call-response (text-block "no such file"))
                                            (list :is-error t)))))))
    ;; The model must see a failed call, not a successful answer that apologizes.
    (is (equal "no such file" (mcp-tool-error-message caught)))))

(test a-task-required-tool-is-refused-by-name
  (let ((caught (tool-error-of (lambda () (task-required-refusal "srv.long-job")))))
    (is (equal "srv.long-job" (mcp-tool-error-tool-name caught)))
    (is (search "task-based execution" (mcp-tool-error-message caught)))))

;;; ---------------------------------------------------------------------------
;;; The native render
;;;

(test the-native-render-is-one-text-block
  (let* ((value (mcp-call-result "srv.read"
                                 (call-response (text-block "one") (text-block "two"))))
         (blocks (render-mcp-result value "srv.read")))
    (is (= 1 (length blocks)))
    (is (eq :text (getf (first blocks) :type)))
    (is (equal "one
two" (getf (first blocks) :text)))))
