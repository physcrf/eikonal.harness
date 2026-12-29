;;;; current.lisp --- installed current Session restoration cases
;;;;
;;;; Port of tests/current.spec.ts.  The original is one `describe' of two cases;
;;;; the same cases are the two tests below, in the same order, over the two
;;;; validators of `current.ts'.

(in-package #:eikonal.harness.session.session-format-catalog/tests)

(in-suite catalog-suite)

(defparameter current-header
  (list :version 5 :id "installed-current" :created-at 1 :is-seeded nil :delegation-depth 0)
  "The minimal installed current logical header the cases build on.")

(defun with-version (header version)
  "HEADER with its :VERSION replaced by VERSION."
  (let ((copy (copy-list header)))
    (setf (getf copy :version) version)
    copy))

(defun request-header-event (reason &optional starts-series (starts-series-p nil))
  "One `request/header' event naming REASON, carrying STARTS-SERIES when given."
  (event :request/header 1 2
         (append (list :header (list :config (list :provider "mock" :model "mock"))
                       :reason reason)
                 (when starts-series-p (list :starts-series starts-series)))))

(defun request-header-artifact (request-header)
  "One artifact over a turn start and REQUEST-HEADER."
  (list :header (copy-list current-header)
        :inherited-event-count 0
        :events (vector (event :turn/start 0 1 (list :turn 1)) request-header)))

(test rejects-version-skew-before-entering-current-session-validation
  (is (raised-with "installed Session format is v5, got v0"
                   (lambda () (validate-installed-current-session-header
                               (with-version current-header 0)))))
  (let ((artifact (list :header (with-version current-header 0)
                        :inherited-event-count 0
                        :events #())))
    (is (raised-with "installed Session format is v5, got v0"
                     (lambda () (validate-installed-current-session-artifact artifact))))))

(test accepts-only-current-request-header-reasons-and-the-true-starts-series-marker
  (is (raised-with "has an invalid reason"
                   (lambda () (validate-installed-current-session-artifact
                               (request-header-artifact (request-header-event :fallback))))))
  (is (raised-with "startsSeries"
                   (lambda () (validate-installed-current-session-artifact
                               (request-header-artifact
                                (request-header-event :initial nil t))))))
  (is (not (raised-p
            (lambda () (validate-installed-current-session-artifact
                        (request-header-artifact
                         (request-header-event :series t t))))))))

(test restores-a-recovery-decision-event
  ;; HN1.6: :turn/recovery is a first-party typed event; the installed
  ;; vocabulary must restore it instead of refusing the whole session.
  (let* ((header (list :type :session :version 5 :id "recovery-event"
                       :created-at 1 :is-seeded nil :delegation-depth 0))
         (restore (restore-of header)))
    (feed restore
          (list (event :turn/start 0 1 (list :turn 1))
                (event :turn/recovery 1 2
                       (list :kind "model-request"
                             :decision "RETRY-MODEL-REQUEST"))
                (event :turn/end 2 3
                       (list :turn 1 :reason (list :kind :completed)))))
    (let ((result (session-format-restore-finish restore)))
      (is (= 3 (length (getf result :events)))))))
