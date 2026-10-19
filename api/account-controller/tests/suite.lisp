;;;; suite.lisp --- the account controller's decisions

(in-package #:eikonal.harness.api.account-controller/tests)

(def-suite account-controller-suite :description "The account controller's decisions.")

(in-suite account-controller-suite)

(defun agent (id status provider)
  (list :id id :status status :provider provider))

(test only-a-running-account-task-counts
  (is (is-running-account-task-p :running "deepseek-account"))
  (is (not (is-running-account-task-p :idle "deepseek-account")))
  (is (not (is-running-account-task-p :running "deepseek-official")))
  (is (not (is-running-account-task-p :throttled "deepseek-account")))
  (is (has-running-account-tasks-p (list (agent "a" :idle "deepseek-account")
                                         (agent "b" :running "deepseek-account"))))
  (is (not (has-running-account-tasks-p (list (agent "a" :idle "deepseek-account")
                                              (agent "b" :running "deepseek-official"))))))

(test a-sign-out-cancels-exactly-the-running-account-tasks
  (let ((cancellations (signed-out-cancellations
                        (list (agent "a" :idle "deepseek-account")
                              (agent "b" :running "deepseek-account")
                              (agent "c" :running "deepseek-official")))))
    (is (= 1 (length cancellations)))
    (let ((cancellation (first cancellations)))
      (is (equal "b" (getf cancellation :agent-id)))
      (is (eq :hook (getf cancellation :kind)))
      (is (equal "deepseek-account/signed-out" (getf cancellation :reason)))
      ;; The queued inbox survives the cancellation.
      (is (getf cancellation :keep-inbox)))))

(test expiry-notifications-are-counted-and-taken-one-at-a-time
  (let ((watcher (make-expiry-watcher)))
    ;; Nothing pending: nothing to yield.
    (is (null (take-expiry-notification watcher)))
    (record-session-expired watcher)
    (record-session-expired watcher)
    (is (= 2 (expiry-watcher-pending watcher)))
    (is (eq :session-expired (take-expiry-notification watcher)))
    (is (eq :session-expired (take-expiry-notification watcher)))
    (is (null (take-expiry-notification watcher)))
    (is (zerop (expiry-watcher-pending watcher)))))

(test a-closed-watcher-stops-counting-and-taking
  (let ((watcher (make-expiry-watcher)))
    (record-session-expired watcher)
    (close-expiry-watcher watcher)
    (is (expiry-watcher-closed-p watcher))
    ;; The count stops moving and taking answers nothing: the stream is over.
    (record-session-expired watcher)
    (is (= 1 (expiry-watcher-pending watcher)))
    (is (null (take-expiry-notification watcher)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'account-controller-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness account controller Common Lisp port~%"
            passed)
    (unless passed
      (error "The account controller test suite failed."))
    passed))
