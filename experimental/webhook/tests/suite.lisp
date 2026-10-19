;;;; suite.lisp --- the webhook runtime

(in-package #:eikonal.harness.experimental.webhook/tests)

(def-suite webhook-suite :description "The webhook rule runtime.")

(in-suite webhook-suite)

(defun delivery (&rest args)
  "A valid delivery, with ARGS overriding a default member.

An override REPLACES its member: appending would leave two and GETF would read
the default."
  (let ((plist (list :kind "github" :source "repo" :delivery-id "d1"
                     :received-at 123 :payload (list "action" "opened"))))
    (loop for (key value) on args by #'cddr
          do (setf plist (loop for (name member) on plist by #'cddr
                               append (list name (if (eq name key) value member)))))
    (apply #'make-verified-webhook-delivery plist)))

(test a-delivery-is-validated-before-sharing
  (is (equal "github" (verified-webhook-delivery-kind (snapshot-delivery (delivery)))))
  (signals error (snapshot-delivery (delivery :kind "")))
  (signals error (snapshot-delivery (delivery :source " ")))
  (signals error (snapshot-delivery (delivery :delivery-id nil)))
  (signals error (snapshot-delivery (delivery :received-at -1)))
  (signals error (snapshot-delivery (delivery :received-at 1.5)))
  ;; The payload survives a JSON round trip.
  (is (equal "opened"
             (eikonal.harness.util.json:json-object-field
              (eikonal.harness.experimental.webhook:verified-webhook-delivery-payload (snapshot-delivery (delivery)))
              "action"))))

(test registering-a-rule-validates-it-and-refuses-a-duplicate
  (let ((runtime (make-webhook-runtime)))
    (signals error (webhook-register runtime (make-webhook-rule :id "" :kind "github" :run #'identity)))
    (signals error (webhook-register runtime (make-webhook-rule :id "r" :kind "" :run #'identity)))
    (signals error (webhook-register runtime (make-webhook-rule :id "r" :kind "github" :run nil)))
    (webhook-register runtime (make-webhook-rule :id "r" :kind "github" :run #'identity))
    (signals error (webhook-register runtime (make-webhook-rule :id "r" :kind "github" :run #'identity)))
    (is (= 1 (webhook-rule-count runtime)))))

(test dispatch-runs-only-the-matching-kind
  (let* ((runtime (make-webhook-runtime))
         (seen '()))
    (webhook-register runtime (make-webhook-rule :id "gh" :kind "github"
                                                 :run (lambda (d)
                                                        (declare (ignore d))
                                                        (push :gh seen))))
    (webhook-register runtime (make-webhook-rule :id "gl" :kind "gitlab"
                                                 :run (lambda (d)
                                                        (declare (ignore d))
                                                        (push :gl seen))))
    (webhook-dispatch runtime (delivery))
    (is (equal '(:gh) seen))))

(test a-rule-request-reaches-the-session-creator
  (let* ((runtime (make-webhook-runtime))
         (requests '()))
    (webhook-register runtime (make-webhook-rule :id "gh" :kind "github"
                                                 :run (lambda (d)
                                                        (declare (ignore d))
                                                        '(:title "x"))))
    (webhook-dispatch runtime (delivery)
                     :create-session (lambda (d id request)
                                       (declare (ignore d))
                                       (push (list id request) requests)))
    (is (equal '(("gh" (:title "x"))) requests))))

(test a-rule-failure-is-contained-and-warned
  (let* ((runtime (make-webhook-runtime))
         (warnings '()))
    (webhook-register runtime (make-webhook-rule :id "gh" :kind "github"
                                                 :run (lambda (d)
                                                        (declare (ignore d))
                                                        (error "boom"))))
    (webhook-dispatch runtime (delivery)
                     :warn (lambda (message) (push message warnings)))
    (is (= 1 (length warnings)))
    (is (search "webhook: provider=\"github\"" (first warnings)))
    (is (search "rule=\"gh\"" (first warnings)))
    (is (search "boom" (first warnings)))))

(test a-disposer-stops-further-dispatch
  (let* ((runtime (make-webhook-runtime))
         (calls 0))
    (let ((dispose (webhook-register runtime (make-webhook-rule :id "gh" :kind "github"
                                                               :run (lambda (d)
                                                                      (declare (ignore d))
                                                                      (incf calls))))))
      (webhook-dispatch runtime (delivery))
      (funcall dispose)
      (webhook-dispatch runtime (delivery))
      (is (= 1 calls))
      (is (= 0 (webhook-rule-count runtime))))))

(test a-closing-runtime-refuses-more-work
  (let ((runtime (make-webhook-runtime)))
    (webhook-register runtime (make-webhook-rule :id "gh" :kind "github" :run #'identity))
    (webhook-close runtime)
    (is (webhook-runtime-closing-p runtime))
    (is (= 0 (webhook-rule-count runtime)))
    (signals error (webhook-dispatch runtime (delivery)))
    (signals error (webhook-register runtime (make-webhook-rule :id "x" :kind "github" :run #'identity)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'webhook-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness webhook Common Lisp port~%"
            passed)
    (unless passed
      (error "The webhook test suite failed."))
    passed))
