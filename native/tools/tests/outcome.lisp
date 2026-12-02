;;;; outcome.lisp --- the outcome projection tests

(in-package #:eikonal.harness.native.tools/tests)

(in-suite tools-suite)

(test projects-a-successful-tool-result-as-ok
  (let ((outcome (tool-outcome (make-tool-result
                                :content (vector (list :type :text :text "ok"))
                                :value (list :path "a")
                                :value-present-p t))))
    (is (eq :ok (getf outcome :status)))
    (is (equal (list :path "a") (getf outcome :value)))
    (is (eq nil (getf outcome :undo-group)))
    (is (not (member :code outcome)))))

(test projects-a-failed-result-with-its-code-and-message
  (let ((outcome (tool-outcome (make-tool-result
                                :content #()
                                :is-error t
                                :error (list :message "missing" :code "FS_NOT_FOUND")))))
    (is (eq :failed (getf outcome :status)))
    (is (equal "FS_NOT_FOUND" (getf outcome :code)))
    (is (equal "missing" (getf outcome :message)))))

(test cancellation-wins-over-an-error-result
  (let ((outcome (tool-outcome (make-tool-result
                                :content #()
                                :is-error t
                                :error (list :message "boom" :code "CODE_RUN_FAILED"))
                               :cancelled t)))
    (is (eq :cancelled (getf outcome :status)))
    (is (equal "ABORTED" (getf outcome :code)))))

(test an-abort-shaped-error-keeps-its-nested-code
  (let ((outcome (tool-outcome (make-tool-result
                                :content #()
                                :is-error t
                                :error (list :message "aborted"
                                             :info (list :name "AbortError"
                                                         :code "ABORTED_BEFORE_DISPATCH"))))))
    (is (equal "ABORTED_BEFORE_DISPATCH" (getf outcome :code)))))

(test reads-a-wire-plist-and-falls-back-to-unknown
  (let ((outcome (tool-outcome (list :content #() :is-error t :error (list :message "x")))))
    (is (eq :failed (getf outcome :status)))
    (is (equal "UNKNOWN" (getf outcome :code)))))

(test materializes-a-typed-result-through-the-object-path
  (let* ((result (make-tool-result
                  :content (vector (list :type :text :text "ok"))
                  :is-error nil
                  :value "v"
                  :value-present-p t))
         (wire (eikonal.harness.native.tools::materialize-final-result result)))
    (is (eq nil (getf wire :is-error)))
    (is (equal "v" (getf wire :value)))
    (is (equal "ok" (getf (aref (getf wire :content) 0) :text)))))

(test execution-view-round-trips-through-its-wire-plist
  (let* ((plist (list :call-id "c1" :name "echo" :arguments (list :text "hi")
                      :token 7 :parent nil :tool-set "s"))
         (execution (execution-from-plist plist)))
    (is (execution-p execution))
    (is (equal "c1" (execution-call-id execution)))
    (is (equal "echo" (execution-name execution)))
    (is (= 7 (execution-token execution)))
    (is (equal (list :token 7 :call-id "c1" :root-call-id nil :name "echo"
                     :retryable nil :signal nil :tool-set "s"
                     :arguments (list :text "hi")
                     :defer-context nil :conclude-turn nil)
               (execution-to-plist execution)))
    (is (eq execution (execution-from-plist execution)))))

(test prints-an-execution-as-its-tool-and-call
  "The printer names the tool and correlation; the arguments stay out."
  (let ((execution (execution-from-plist
                    (list :call-id "c1" :name "read"
                          :arguments (list :file-path "/very/long/path.txt")))))
    (is (search "read" (princ-to-string execution)))
    (is (search "c1" (princ-to-string execution)))
    (is (not (search "/very/long/path.txt" (princ-to-string execution))))))

(test normalizes-a-pre-execute-decision-into-an-object
  "The waterfall still speaks a plist; the pipeline reads named slots."
  (let ((decision (tool-decision-from-plist
                   (list :kind :deny :reason "no" :info (list :code "NO")
                         :source :listener))))
    (is (tool-decision-p decision))
    (is (eq :deny (tool-decision-kind decision)))
    (is (equal "no" (tool-decision-reason decision)))
    (is (equal '(:code "NO") (tool-decision-info decision)))
    (is (eq :listener (tool-decision-source decision)))
    (is (equal (list :kind :deny :reason "no" :info (list :code "NO")
                     :source :listener)
               (tool-decision-to-plist decision))))
  (let ((allow (tool-decision-from-plist (list :kind :allow))))
    (is (eq :allow (tool-decision-kind allow)))
    (is (null (tool-decision-reason allow)))
    (is (equal '(:kind :allow) (tool-decision-to-plist allow)))))

(test prints-a-tool-and-a-decision-for-the-repl
  (let ((tool (make-instance 'tool
                             :name "demo"
                             :description "a demo"
                             :parameters nil
                             :output nil
                             :args-class nil
                             :args-decoder nil)))
    (is (search "demo" (princ-to-string tool))))
  (let ((decision (tool-decision-from-plist
                   (list :kind :deny :reason "no" :source :listener))))
    (is (search "deny" (princ-to-string decision)))
    (is (search "no" (princ-to-string decision)))
    (is (search "listener" (princ-to-string decision)))))
