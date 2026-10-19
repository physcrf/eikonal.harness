;;;; suite.lisp --- the OTel decisions

(in-package #:eikonal.harness.telemetry.otel/tests)

(def-suite otel-suite :description "The OTel telemetry decisions.")

(in-suite otel-suite)

(defun header-value (options name)
  (cdr (assoc name (getf options :headers) :test #'equal)))

(test headers-parse-and-skip-malformed-entries
  (is (equal '(("x-a" . "1") ("x-b" . "2")) (parse-otlp-headers "x-a=1,x-b=2")))
  (is (equal '(("a" . "1")) (parse-otlp-headers "a=1,bad")))
  (is (null (parse-otlp-headers nil))))

(test explicit-options-win-over-the-environment
  ;; Defaults when neither is set.
  (let ((options (log-transport-options (list :url "https://collector/v1/logs"))))
    (is (= 10000 (getf options :timeout-millis)))
    (is (equal "none" (getf options :compression)))
    (is (getf options :keep-alive))
    (is (equal "application/json" (header-value options "Content-Type"))))
  ;; The environment supplies values…
  (let ((options (log-transport-options
                  (list :url "https://collector/v1/logs")
                  '(("OTEL_EXPORTER_OTLP_LOGS_TIMEOUT" . "2500")
                    ("OTEL_EXPORTER_OTLP_LOGS_COMPRESSION" . "gzip")
                    ("OTEL_EXPORTER_OTLP_LOGS_HEADERS" . "x-env=1")))))
    (is (= 2500 (getf options :timeout-millis)))
    (is (equal "gzip" (getf options :compression)))
    (is (equal "1" (header-value options "x-env"))))
  ;; …and an explicit option still wins.
  (let ((options (log-transport-options
                  (list :url "https://collector/v1/logs" :timeout-millis 100
                        :compression "none" :headers '(("x-env" . "2")))
                  '(("OTEL_EXPORTER_OTLP_LOGS_TIMEOUT" . "2500")
                    ("OTEL_EXPORTER_OTLP_LOGS_COMPRESSION" . "gzip")
                    ("OTEL_EXPORTER_OTLP_LOGS_HEADERS" . "x-env=1")))))
    (is (= 100 (getf options :timeout-millis)))
    (is (equal "none" (getf options :compression)))
    ;; The deployment's own header replaces the environment's of the same name.
    (is (equal "2" (header-value options "x-env")))))

(test a-transport-refuses-a-bad-timeout-or-compression
  (let ((caught nil))
    (handler-case (log-transport-options (list :url "u" :timeout-millis 0))
      (error () (setf caught t)))
    (is (not (null caught))))
  (let ((caught nil))
    (handler-case (log-transport-options (list :url "u" :compression "zstd"))
      (error () (setf caught t)))
    (is (not (null caught)))))

(test an-event-record-defaults-its-severity
  (let ((record (normalize-event-record (list :event-name "session.started" :body "started"
                                              :timestamp 1704164645000))))
    (is (= 9 (getf record :severity)))
    (is (null (getf record :attributes))))
  (let ((record (normalize-event-record (list :event-name "x" :body "b" :timestamp 0
                                              :severity 13
                                              :attributes '(("k" . "v"))))))
    (is (= 13 (getf record :severity)))
    (is (equal "v" (cdr (assoc "k" (getf record :attributes) :test #'equal))))))

(test an-event-record-refuses-what-it-cannot-export
  (flet ((refused-p (record)
           (let ((caught nil))
             (handler-case (normalize-event-record record)
               (error () (setf caught t)))
             caught)))
    (is (refused-p (list :event-name "" :body "b" :timestamp 0)))
    (is (refused-p (list :event-name "x" :body 42 :timestamp 0)))
    (is (refused-p (list :event-name "x" :body "b" :timestamp -1)))
    (is (refused-p (list :event-name "x" :body "b" :timestamp 0 :severity 0)))
    (is (refused-p (list :event-name "x" :body "b" :timestamp 0 :severity 25)))
    ;; Attributes: one nesting level of scalars only.
    (is (refused-p (list :event-name "x" :body "b" :timestamp 0
                         :attributes '(("k" . (1 2))))))
    (is (refused-p (list :event-name "x" :body "b" :timestamp 0
                         :attributes '(("k" . (("n" ("m" . "v"))))))))))

(test an-attribute-object-of-scalars-passes
  (is (valid-event-attributes-p '(("k" . "v") ("n" . 1) ("b" . t))))
  (is (valid-event-attributes-p '(("obj" . (("a" . "b") ("c" . 2)))))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'otel-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness OTel telemetry Common Lisp port~%"
            passed)
    (unless passed
      (error "The OTel telemetry test suite failed."))
    passed))
