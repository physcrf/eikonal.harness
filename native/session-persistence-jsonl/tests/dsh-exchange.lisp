;;;; dsh-exchange.lisp --- explicit import/export cases for the dsh v4 baseline

(in-package #:eikonal.harness.native.session-persistence-jsonl/tests)

(in-suite jsonl-suite)

(defun exchange-text (&rest records)
  "RECORDS as newline-terminated JSONL text."
  (with-output-to-string (out)
    (dolist (record records)
      (write-string (json-stringify record) out)
      (write-char #\Newline out))))

(defun exchange-header (version id &key seeded)
  "One physical header of VERSION and ID."
  (list :type :session :version version :id id :created-at 1000
        :cwd "/work" :is-seeded seeded :delegation-depth 0))

(defun exchange-native-events ()
  "A valid one-turn log carrying the native-only rows export must report."
  (list (turn-start 0)
        (list :type :turn/checkpoint :seq 1 :time 2 :data (list :reason :pre-turn))
        (list :type :turn/recovery :seq 2 :time 3
              :data (list :kind "model-request"
                          :decision "RETRY-MODEL-REQUEST"))
        (turn-end 3)))

(defun exchange-native-artifact ()
  "A validated current artifact over EXCHANGE-NATIVE-EVENTS."
  (multiple-value-bind (artifact version)
      (import-dsh-session
       (apply #'exchange-text
              (cons (exchange-header 5 "native-source")
                    (exchange-native-events))))
    (declare (ignore version))
    artifact))

(defun exchange-json-records (text)
  "TEXT's non-empty JSONL records, each parsed."
  (loop for line in (uiop:split-string text :separator '(#\Newline))
        when (plusp (length line))
          collect (json-parse line)))

;;; ---------------------------------------------------------------------------
;;; Import
;;; ---------------------------------------------------------------------------

(test imports-a-dsh-v4-log-into-a-current-artifact
  (multiple-value-bind (artifact version)
      (import-dsh-session
       (exchange-text (exchange-header 4 "dsh-source")
                      (turn-start 0) (turn-end 1)))
    (is (eql 4 version))
    (is (eql 5 (getf (getf artifact :header) :version)))
    (is (equal "dsh-source" (getf (getf artifact :header) :id)))
    (is (= 2 (length (getf artifact :events))))
    (is (eql 0 (getf artifact :inherited-event-count)))))

(test imports-an-older-dsh-generation-through-the-chain
  (multiple-value-bind (artifact version)
      (import-dsh-session
       (exchange-text (exchange-header 2 "dsh-v2")
                      (turn-start 0) (turn-end 1)))
    (is (eql 2 version))
    (is (eql 5 (getf (getf artifact :header) :version)))
    (is (plusp (length (getf artifact :events))))))

(test imports-the-oldest-dsh-generation-through-the-chain
  (multiple-value-bind (artifact version)
      (import-dsh-session
       (exchange-text
        (list :type :session :version 0 :id "dsh-v0" :created-at 1
              :cwd "/work" :delegation-depth 0)
        (turn-start 0) (turn-end 1)))
    (is (eql 0 version))
    (is (eql 5 (getf (getf artifact :header) :version)))
    (is (plusp (length (getf artifact :events))))))

(test imports-octets-identically-to-text
  (let ((text (exchange-text (exchange-header 4 "dsh-octets")
                             (turn-start 0) (turn-end 1))))
    (multiple-value-bind (from-text text-version) (import-dsh-session text)
      (multiple-value-bind (from-octets octets-version)
          (import-dsh-session
           (sb-ext:string-to-octets text :external-format :utf-8))
        (is (deep-equal-json from-text from-octets))
        (is (eql text-version octets-version))))))

(test import-refuses-a-dsh-event-this-build-does-not-declare
  (let ((text (exchange-text
               (exchange-header 4 "unported")
               (list :type :team/mode :seq 0 :time 1 :data (list :mode :auto)))))
    (is (signalled-with "unknown event type"
                        (lambda () (import-dsh-session text))))))

(test import-preserves-an-ignorable-external-event
  (multiple-value-bind (artifact version)
      (import-dsh-session
       (exchange-text (exchange-header 4 "external")
                      (list :type :external/plugin :seq 0 :time 1
                            :ignorable t :data (list :value 1))))
    (declare (ignore version))
    (is (eql 5 (getf (getf artifact :header) :version)))
    (is (eq :external/plugin (getf (aref (getf artifact :events) 0) :type)))))

;;; ---------------------------------------------------------------------------
;;; Export
;;; ---------------------------------------------------------------------------

(test dsh-v4-export-baseline-is-the-last-upstream-generation
  (is (= 66 (hash-table-count +dsh-v4-event-types+)))
  (is (gethash :developer/message +dsh-v4-event-types+))
  (is (not (gethash :turn/recovery +dsh-v4-event-types+)))
  (let ((native-only '()))
    (maphash (lambda (type present)
               (declare (ignore present))
               (unless (gethash type +dsh-v4-event-types+)
                 (push type native-only)))
             +known-session-event-types+)
    (is (equal '(:action-space/selected :request/versions :tool/timing
                 :turn/checkpoint :turn/recovery)
               (sort native-only #'string< :key #'symbol-name)))))

(test exports-native-only-events-as-ignorable-and-reports-them
  (let ((artifact (exchange-native-artifact)))
    (multiple-value-bind (text report) (export-dsh-session artifact)
      (is (= 4 (getf report :version)))
      (is (= 4 (getf report :event-count)))
      (is (equal '(:turn/checkpoint :turn/recovery)
                 (getf report :native-event-types)))
      (is (equal '(1 2) (getf report :marked-ignorable)))
      (is (equal '("turn/checkpoint" "turn/recovery")
                 (loop for entry in (getf report :native-events)
                       collect (string-downcase (symbol-name (getf entry :type))))))
      (is (every (lambda (entry) (getf entry :marked-ignorable))
                 (getf report :native-events)))
      (let* ((records (exchange-json-records text))
             (header (first records))
             (events (rest records)))
        (is (= 5 (length records)))
        (is (eql 4 (nth-value 0 (json-object-field header "version"))))
        (is (equal "turn/checkpoint"
                   (nth-value 0 (json-object-field (second events) "type"))))
        (is (eq t (nth-value 0 (json-object-field (second events) "ignorable"))))
        (is (eq t (nth-value 0 (json-object-field (third events) "ignorable"))))
        ;; Export did not mutate the source artifact.
        (is (not (getf (aref (getf artifact :events) 1) :ignorable)))))))

(test export-refuses-native-only-events-when-asked
  (let ((condition (signalled-condition
                    (lambda ()
                      (export-dsh-session (exchange-native-artifact)
                                          :native-events :refuse)))))
    (is (typep condition 'dsh-session-export-error))
    (is (equal '(1 2)
               (mapcar (lambda (entry) (getf entry :seq))
                       (dsh-session-export-error-events condition))))
    (is (search "turn/checkpoint" (princ-to-string condition)))
    (is (search "turn/recovery" (princ-to-string condition)))))

(test export-reports-nothing-for-a-log-without-native-only-events
  (let* ((artifact (import-dsh-session
                    (exchange-text (exchange-header 4 "plain")
                                   (turn-start 0) (turn-end 1))))
         (report (nth-value 1 (export-dsh-session artifact))))
    (is (equal '() (getf report :native-events)))
    (is (equal '() (getf report :native-event-types)))
    (is (equal '() (getf report :marked-ignorable)))))

(test export-redacts-credentials-unless-asked-not-to
  (let* ((secret "sk-live-0123456789abcdef")
         (artifact
           (import-dsh-session
            (exchange-text
             (exchange-header 4 "redacted")
             (list :type :feedback/record :seq 0 :time 1
                   :data (list :text secret))))))
    (multiple-value-bind (redacted report) (export-dsh-session artifact)
      (declare (ignore report))
      (is (search +redacted-text+ redacted))
      (is (not (search secret redacted))))
    (multiple-value-bind (plain report)
        (export-dsh-session artifact :redact nil)
      (declare (ignore report))
      (is (search secret plain)))))

;;; ---------------------------------------------------------------------------
;;; Round trip
;;; ---------------------------------------------------------------------------

(test round-trips-through-dsh-v4-with-the-reported-markers
  (let ((artifact (exchange-native-artifact)))
    (multiple-value-bind (text report) (export-dsh-session artifact)
      (declare (ignore report))
      (multiple-value-bind (again version) (import-dsh-session text)
        (is (eql 4 version))
        (is (deep-equal-json (getf artifact :header) (getf again :header)))
        (is (= (getf artifact :inherited-event-count)
               (getf again :inherited-event-count)))
        (let ((expected
                (map 'vector
                     (lambda (event)
                       (if (member (getf event :type)
                                   '(:turn/checkpoint :turn/recovery))
                           (let ((copy (copy-list event)))
                             (setf (getf copy :ignorable) t)
                             copy)
                           event))
                     (getf artifact :events))))
          (is (deep-equal-json expected (getf again :events))))))))

(test round-trips-a-seeded-artifacts-inherited-cut
  (let* ((artifact
           (import-dsh-session
            (exchange-text
             (exchange-header 5 "seeded-cut" :seeded t)
             (list :type :feedback/record :seq 0 :time 1
                   :data (list :text "inherited"))
             (list :type :session/end-seed :seq 1 :time 2
                   :data (list :inherited t))
             (list :type :feedback/record :seq 2 :time 3
                   :data (list :text "local"))))))
    (is (= 1 (getf artifact :inherited-event-count)))
    (multiple-value-bind (text report) (export-dsh-session artifact)
      (declare (ignore report))
      (multiple-value-bind (again version) (import-dsh-session text)
        (is (eql 4 version))
        (is (eq t (getf (getf again :header) :is-seeded)))
        (is (= 1 (getf again :inherited-event-count)))))))
