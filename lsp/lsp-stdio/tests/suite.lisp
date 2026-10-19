;;;; suite.lisp --- framing and capability negotiation

(in-package #:eikonal.harness.lsp.lsp-stdio/tests)

(def-suite lsp-stdio-suite :description "The LSP stdio framing and capability questions.")

(in-suite lsp-stdio-suite)

(defun octets (text)
  (sb-ext:string-to-octets text :external-format :utf-8))

(defun refused-p (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (error () (setf caught t)))
    caught))

;;; ---------------------------------------------------------------------------
;;; Encoding
;;;

(test an-encoded-message-carries-its-byte-length
  (let ((framed (encode-message (list "jsonrpc" "2.0" "id" 1 "method" "initialize"))))
    (is (eql 0 (search "Content-Length: " framed)))
    (is (search (format nil "~c~c~c~c" #\Return #\Newline #\Return #\Newline) framed))
    ;; The declared length is the body's byte count, and the body parses back.
    (let* ((separator (search (format nil "~c~c~c~c" #\Return #\Newline #\Return #\Newline) framed))
           (body (subseq framed (+ separator 4)))
           (declared (parse-integer framed :start (length "Content-Length: ")
                                    :end separator)))
      (is (= (length (octets body)) declared))
      (is (equal "initialize" (eikonal.harness.util.json:json-object-field
                               (eikonal.harness.util.json:json-parse body) "method"))))))

(test a-non-ascii-body-is-measured-in-bytes
  (let* ((framed (encode-message (list "text" "héllo")))
         (separator (search (format nil "~c~c~c~c" #\Return #\Newline #\Return #\Newline) framed))
         (declared (parse-integer framed :start (length "Content-Length: ") :end separator))
         (body (subseq framed (+ separator 4))))
    ;; "héllo" holds one two-byte character, so the byte count exceeds the character count.
    (is (> declared (length body)))))

;;; ---------------------------------------------------------------------------
;;; Decoding
;;;

(test a-complete-frame-decodes-to-its-message
  (let* ((decoder (make-message-decoder :max-message-bytes 1000))
         (messages (message-decoder-push decoder
                                         (octets (encode-message (list "id" 7 "result" t))))))
    (is (= 1 (length messages)))
    (is (= 7 (eikonal.harness.util.json:json-object-field (first messages) "id")))))

(test a-frame-split-across-chunks-resumes
  (let* ((decoder (make-message-decoder :max-message-bytes 1000))
         (framed (octets (encode-message (list "id" 1 "result" "ok"))))
         (split (floor (length framed) 2)))
    (is (null (message-decoder-push decoder (subseq framed 0 split))))
    (let ((messages (message-decoder-push decoder (subseq framed split))))
      (is (= 1 (length messages)))
      (is (equal "ok" (eikonal.harness.util.json:json-object-field (first messages) "result"))))))

(test two-frames-in-one-chunk-both-decode-in-order
  (let* ((decoder (make-message-decoder :max-message-bytes 1000))
         (chunk (octets (concatenate 'string
                                     (encode-message (list "id" 1))
                                     (encode-message (list "id" 2)))))
         (messages (message-decoder-push decoder chunk)))
    (is (= 2 (length messages)))
    (is (= 1 (eikonal.harness.util.json:json-object-field (first messages) "id")))
    (is (= 2 (eikonal.harness.util.json:json-object-field (second messages) "id")))))

(test an-oversized-body-and-a-missing-length-are-refused
  ;; A body above the limit is refused before its bytes are buffered.
  (let ((decoder (make-message-decoder :max-message-bytes 4)))
    (is (refused-p (lambda ()
                     (message-decoder-push decoder
                                           (octets (encode-message (list "id" 1))))))))
  ;; A header without Content-Length is refused.
  (let ((decoder (make-message-decoder :max-message-bytes 100)))
    (is (refused-p (lambda ()
                     (message-decoder-push decoder
                                           (octets (format nil "X: 1~c~c~c~c{}" #\Return #\Newline
                                                           #\Return #\Newline)))))))
  ;; A non-numeric length is refused too.
  (let ((decoder (make-message-decoder :max-message-bytes 100)))
    (is (refused-p (lambda ()
                     (message-decoder-push decoder
                                           (octets (format nil "Content-Length: abc~c~c~c~c{}"
                                                           #\Return #\Newline #\Return #\Newline))))))))

(test a-body-that-is-not-json-is-refused
  (let* ((decoder (make-message-decoder :max-message-bytes 100))
         (framed (format nil "Content-Length: 5~c~c~c~cnotjs" #\Return #\Newline #\Return #\Newline)))
    (is (refused-p (lambda () (message-decoder-push decoder (octets framed)))))))

(test a-header-without-a-terminator-is-bounded
  (let ((decoder (make-message-decoder :max-message-bytes 100)))
    (is (refused-p (lambda ()
                     (message-decoder-push decoder
                                           (octets (make-string (+ +max-header-bytes+ 10)
                                                                :initial-element #\A))))))))

;;; ---------------------------------------------------------------------------
;;; Capabilities
;;;

(test each-operation-names-its-request-method
  (is (equal "textDocument/definition" (request-method :go-to-definition)))
  (is (equal "textDocument/references" (request-method :find-references)))
  (is (equal "textDocument/implementation" (request-method :go-to-implementation)))
  (is (equal "textDocument/hover" (request-method :hover)))
  (is (refused-p (lambda () (request-method :rename)))))

(test a-operation-is-supported-when-its-provider-member-is-present
  (let ((capabilities (list "definitionProvider" t
                            "referencesProvider" (list "workDoneProgress" t)
                            "hoverProvider" :false)))
    (is (supports-operation capabilities :go-to-definition))
    ;; An options object counts as support.
    (is (supports-operation capabilities :find-references))
    ;; An explicit false and an absent member do not.
    (is (not (supports-operation capabilities :hover)))
    (is (not (supports-operation capabilities :go-to-implementation)))))

(test transient-open-follows-the-sync-form
  ;; The legacy enum: 1 (Full) and 2 (Incremental) imply open/close, 0 (None) does not.
  (is (supports-transient-open 1))
  (is (supports-transient-open 2))
  (is (not (supports-transient-open 0)))
  ;; The options form requires an explicit openClose.
  (is (supports-transient-open (list "openClose" t "change" 1)))
  (is (not (supports-transient-open (list "change" 1))))
  (is (not (supports-transient-open nil))))

(test the-position-encoding-is-utf-16-or-refused
  (is (equal "utf-16" (negotiate-position-encoding nil)))
  (is (equal "utf-16" (negotiate-position-encoding "utf-16")))
  (let ((caught nil))
    (handler-case (negotiate-position-encoding "utf-8")
      (error (condition) (setf caught (princ-to-string condition))))
    (is (search "utf-8" caught))))

(eikonal.harness.util.test-support:define-test-runner run-tests lsp-stdio-suite "Harness LSP stdio Common Lisp port")
