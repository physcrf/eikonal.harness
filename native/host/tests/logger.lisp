;;;; logger.lisp --- format control, sink, levels

(in-package #:eikonal.harness.native.host/tests)

(in-suite host-suite)

(defvar *log-messages* '()
  "Messages collected by the sink of the current logger test.")

(defun collecting-sink (message)
  (push message *log-messages*))

(defun last-log-text ()
  (message-text (first *log-messages*)))

(test logger-warn-formats-control-and-arguments
  (setf *log-messages* '())
  (let ((host (make-host-context :name "logger-test" :log-sink #'collecting-sink)))
    (logger-warn (context-logger host) "value ~a and ~s" 42 "text")
    (is (= 1 (length *log-messages*)))
    (is (string= "value 42 and \"text\"" (last-log-text)))
    (let ((message (first *log-messages*)))
      (is (eq :warn (message-type message)))
      (is (= +log-warn+ (message-level message)))
      (is (string= "logger-test" (message-name message))))))

(test logger-logs-a-preformatted-message
  (setf *log-messages* '())
  (let ((host (make-host-context :log-sink #'collecting-sink)))
    (logger-info (context-logger host "custom") "plain message")
    (is (string= "plain message" (last-log-text)))
    (is (string= "custom" (message-name (first *log-messages*))))))

(test logger-accepts-a-condition
  (setf *log-messages* '())
  (let ((host (make-host-context :log-sink #'collecting-sink)))
    (logger-error (context-logger host)
                  "~a"
                  (make-condition 'simple-error
                                  :format-control "something broke"))
    (is (search "something broke" (last-log-text)))))

(test context-log-error-swallows-the-logging-failure
  (setf *log-messages* '())
  (let ((host (make-host-context :log-sink #'collecting-sink)))
    (is (null (context-log-error host
                                 (make-condition 'simple-error
                                                 :format-control "reported"))))
    (is (search "reported" (last-log-text)))))

(test the-threshold-drops-chattier-levels
  (setf *log-messages* '())
  (let ((host (make-host-context :log-sink #'collecting-sink
                                 :log-threshold +log-warn+))
        (logger nil))
    (setf logger (context-logger host))
    (logger-debug logger "debug")
    (logger-info logger "info")
    (logger-warn logger "warn")
    (logger-error logger "error")
    (is (= 2 (length *log-messages*)))
    (is (equal '("warn" "error")
               (mapcar #'message-text (reverse *log-messages*))))))

(test a-logger-level-overrides-the-service-threshold
  (setf *log-messages* '())
  (let* ((host (make-host-context :log-sink #'collecting-sink
                                  :log-threshold +log-warn+))
         (logger (make-logger :name "verbose"
                              :service (context-logger-service host)
                              :level +log-debug+)))
    (logger-debug logger "kept")
    (is (= 1 (length *log-messages*)))
    (is (string= "kept" (last-log-text)))))

(test logger-redacts-credential-text-at-the-sink
  ;; HA1.6: the pluggable logger sink must not receive a rendered credential.
  (setf *log-messages* '())
  (let ((host (make-host-context :log-sink #'collecting-sink)))
    (logger-warn (context-logger host) "token ~a" "sk-live-0123456789abcdef")
    (is (search eikonal.harness.util.redaction:+redacted-text+
                (last-log-text)))
    (is (not (search "sk-live-0123456789abcdef" (last-log-text))))))
