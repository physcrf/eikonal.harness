;;;; typed-content.lisp --- the typed tool-call block

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defparameter +tool-call-plist+
  (list :type :tool-call :id "call-1" :name "read" :arguments "{\"path\":\"a\"}")
  "One wire tool-call block.")

(test decodes-a-tool-call-block-through-the-shared-accessors
  (let ((block (decode-tool-call-block +tool-call-plist+)))
    (is (tool-call-block-p block))
    (is (eq :tool-call (content-block-type block)))
    (is (equal "call-1" (content-block-id block)))
    (is (equal "read" (content-block-name block)))
    (is (equal "{\"path\":\"a\"}" (content-block-arguments block)))
    (is (equalp +tool-call-plist+ (encode-tool-call-block block)))))

(test decoding-a-tool-call-block-is-idempotent
  (let* ((block (decode-tool-call-block +tool-call-plist+)))
    (is (eq block (decode-tool-call-block block)))))
