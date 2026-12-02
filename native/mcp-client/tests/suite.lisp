;;;; suite.lisp --- names, plans, and the reconnect policy

(in-package #:eikonal.harness.native.mcp-client/tests)

(def-suite mcp-client-suite :description "The MCP client's naming and policy decisions.")

(in-suite mcp-client-suite)

;;; ---------------------------------------------------------------------------
;;; Public names
;;;

(test a-clean-name-is-verbatim
  (is (equal "mcp__files__read_file" (public-tool-name "files" "read_file")))
  ;; Hyphens and digits are legal in a DeepSeek function name.
  (is (equal "mcp__git-2__log" (public-tool-name "git-2" "log"))))

(test a-lossy-name-gets-a-hash-suffix
  (let ((name (public-tool-name "files" "read.file")))
    ;; The dotted character is replaced, and the identity hash keeps two such tools apart.
    (is (search "mcp__files__read_file" name))
    ;; Nothing is truncated when the name is short, so only the hash is appended.
    (is (<= (length name) +max-public-name-length+))
    (is (= (+ (length "mcp__files__read_file") 1 +public-name-hash-length+) (length name)))
    (is (not (equal name (public-tool-name "files" "read_file")))))
  ;; Two raw names that normalize alike still differ.
  (is (not (equal (public-tool-name "s" "a.b") (public-tool-name "s" "a_b")))))

(test a-long-name-is-truncated-with-the-hash
  (let* ((raw (make-string 80 :initial-element #\a))
         (name (public-tool-name "server" raw)))
    (is (= +max-public-name-length+ (length name)))
    (is (search "_" (subseq name (- (length name) +public-name-hash-length+ 1)
                            (- (length name) +public-name-hash-length+))))))

;;; ---------------------------------------------------------------------------
;;; The plan
;;;

(test a-plan-keeps-the-servers-order
  (let ((plan (mcp-tool-plan "files" '("read" "write"))))
    (is (equal '("mcp__files__read" "mcp__files__write") (mapcar #'car plan)))
    (is (equal "read" (cdr (first plan))))))

(test a-duplicated-raw-name-is-refused
  (let ((caught (handler-case (progn (mcp-tool-plan "files" '("read" "read")) nil)
                  (duplicate-tool-list-error (condition) condition))))
    (is (equal "files" (duplicate-tool-list-error-server caught)))
    (is (equal "read" (duplicate-tool-list-error-name caught)))))

(test two-raw-names-that-normalize-alike-stay-distinct
  ;; The identity hash exists so a lossy normalization does not merge two tools; the plan
  ;; therefore registers both rather than refusing the list.
  (let ((plan (mcp-tool-plan "files" '("a.b" "a_b"))))
    (is (= 2 (length plan)))
    (is (not (equal (ca-first (first plan)) (ca-first (second plan)))))
    (is (equal "a.b" (cdr (first plan))))
    (is (equal "a_b" (cdr (second plan))))))

;;; ---------------------------------------------------------------------------
;;; The reconnect policy
;;;

(test the-defaults-apply-when-nothing-is-stated
  (let ((policy (resolve-reconnect-policy '() "mcp.files")))
    (is (= 5 (getf policy :max-attempts)))
    (is (= 500 (getf policy :initial-delay-ms)))
    (is (= 10000 (getf policy :max-delay-ms)))))

(test a-stated-policy-overrides-the-defaults
  (let ((policy (resolve-reconnect-policy (list :max-attempts 2 :initial-delay-ms 100
                                                :max-delay-ms 200)
                                          "mcp.files")))
    (is (= 2 (getf policy :max-attempts)))
    (is (= 100 (getf policy :initial-delay-ms)))
    (is (= 200 (getf policy :max-delay-ms)))))

(test an-impossible-policy-is-refused-with-its-path
  (flet ((message-of (config)
           (handler-case (progn (resolve-reconnect-policy config "mcp.files") nil)
             (error (condition) (princ-to-string condition)))))
    (is (search "mcp.files" (message-of (list :max-attempts -1))))
    (is (search "non-negative" (message-of (list :initial-delay-ms -5))))
    (is (search "must not exceed" (message-of (list :initial-delay-ms 500
                                                     :max-delay-ms 100))))))

(defun ca-first (entry) (car entry))

(eikonal.harness.util.test-support:define-test-runner run-tests mcp-client-suite "Harness MCP client Common Lisp port")
