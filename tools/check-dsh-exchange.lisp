;;;; check-dsh-exchange.lisp --- HN1.6.3 migration probe
;;;;
;;;;   sbcl --non-interactive --load tools/check-dsh-exchange.lisp
;;;;
;;;; Drives the explicit dsh import/export path end to end: a dsh v4 log with a
;;;; native-only recovery row is imported into a current v5 artifact, exported
;;;; back to dsh v4 (which must report and mark that row), and imported again.
;;;; The probe also refuses a dsh event this build does not declare, so the
;;;; import-side vocabulary gap stays visible rather than looking like success.

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))
(in-package #:cl-user)

(asdf:load-system "eikonal.harness.native.session-persistence-jsonl")

(defparameter *checks* 0)
(defparameter *failures* 0)

(defun probe-check (label ok)
  (incf *checks*)
  (unless ok
    (incf *failures*)
    (format t "~%FAILED: ~a~%" label))
  ok)

(defun probe-jsonl (&rest records)
  (with-output-to-string (out)
    (dolist (record records)
      (write-string (eikonal.harness.util.json:json-stringify record) out)
      (write-char #\Newline out))))

(defun probe-import (text)
  (eikonal.harness.native.session-persistence-jsonl:import-dsh-session text))

(defun probe-export (artifact &key (native-events :mark-ignorable))
  (eikonal.harness.native.session-persistence-jsonl:export-dsh-session
   artifact :native-events native-events))

(defparameter *v4-text*
  (probe-jsonl
   (list :type :session :version 4 :id "probe-v4" :created-at 1000
         :cwd "/work" :is-seeded nil :delegation-depth 0)
   (list :type :turn/start :seq 0 :time 1 :data (list :turn 1))
   (list :type :turn/recovery :seq 1 :time 2
         :data (list :kind "model-request" :decision "RETRY-MODEL-REQUEST"))
   (list :type :turn/end :seq 2 :time 3
         :data (list :turn 1 :reason (list :kind :completed))))
  "One dsh v4 log carrying a recovery decision the last dsh generation did not declare.")

(multiple-value-bind (artifact source-version) (probe-import *v4-text*)
  (probe-check "import reports the dsh source version" (eql source-version 4))
  (probe-check "import answers a current header"
               (eql 5 (getf (getf artifact :header) :version)))
  (probe-check "import keeps the recovery row"
               (eq :turn/recovery (getf (aref (getf artifact :events) 1) :type)))
  (multiple-value-bind (exported report) (probe-export artifact)
    (probe-check "export reports the native-only type"
                 (equal '(:turn/recovery) (getf report :native-event-types)))
    (probe-check "export marks exactly one row"
                 (equal '(1) (getf report :marked-ignorable)))
    (probe-check "export names the dsh v4 header"
                 (search "\"version\":4" exported))
    (multiple-value-bind (again again-version) (probe-import exported)
      (probe-check "re-import reports the exported version"
                   (eql again-version 4))
      (probe-check "re-import answers a current header"
                   (eql 5 (getf (getf again :header) :version)))
      (probe-check "re-import keeps the event count"
                   (= (length (getf artifact :events))
                      (length (getf again :events))))
      (probe-check "re-import carries the exported ignorable marker"
                   (eq t (getf (aref (getf again :events) 1) :ignorable)))))
  (let ((condition
          (handler-case
              (progn (probe-export artifact :native-events :refuse) nil)
            (error (condition) condition))))
    (probe-check "export refusal is a dsh-session-export-error"
                 (typep condition
                        'eikonal.harness.native.session-persistence-jsonl:dsh-session-export-error))
    (probe-check "export refusal names the native-only event"
                 (and condition
                      (search "turn/recovery" (princ-to-string condition))))))

(let ((condition
        (handler-case
            (progn
              (probe-import
               (probe-jsonl
                (list :type :session :version 4 :id "probe-unported" :created-at 1000
                      :cwd "/work" :is-seeded nil :delegation-depth 0)
                (list :type :team/mode :seq 0 :time 1 :data (list :mode :auto))))
              nil)
          (error (condition) condition))))
  (probe-check "import refuses an event this build does not declare"
               (and condition
                    (search "unknown event type"
                            (princ-to-string condition)))))

(format t "~%@@@ DSH-EXCHANGE-PROBE: checks = ~d, failures = ~d~%" *checks* *failures*)
(format t "~%@@@ DSH-EXCHANGE-PROBE-OK~%")
(uiop:quit (if (zerop *failures*) 0 1))
