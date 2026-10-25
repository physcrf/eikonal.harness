;;;; decode.lisp --- the durable record and change decoders

(in-package #:eikonal.harness.schedule.schedule/tests)

(in-suite schedule-suite)

(defun refusal-of (kind thunk)
  "The SCHEDULE-LOG-ERROR message THUNK raises."
  (declare (ignore kind))
  (handler-case (progn (funcall thunk) nil)
    (schedule-log-error (condition) (schedule-log-error-message condition))))

(defun json-record (&rest members)
  "A string-keyed record plist from MEMBERS, a flat name/value list."
  members)

(test a-current-after-record-decodes-its-committed-target
  (let ((record (decode-schedule-record
                 (json-record "id" "schedule-1" "kind" "after"
                              "title" "Remind" "prompt" "water"
                              "afterSeconds" 60
                              "scheduledAt" "2024-01-02T03:05:05.000Z"))))
    (is (equal "schedule-1" (getf record :id)))
    (is (eq :after (getf record :kind)))
    (is (equal "Remind" (getf record :title)))
    (is (= 60 (getf record :after-seconds)))
    (is (equal "2024-01-02T03:05:05.000Z" (getf record :scheduled-at)))))

(test a-record-without-a-title-is-only-readable-as-history
  ;; The version-1 shape predates titles, so the legacy decoder admits it.
  (let ((record (decode-legacy-schedule-record
                 (json-record "id" "schedule-1" "kind" "at" "prompt" "p"
                              "scheduledAt" "2024-01-02T03:05:05.000Z"))))
    (is (null (getf record :title)))
    (is (eq :at (getf record :kind))))
  ;; The current decoder requires one.
  (is (search "title is required"
              (refusal-of :log
                          (lambda ()
                            (decode-schedule-record
                             (json-record "id" "schedule-1" "kind" "at" "prompt" "p"
                                          "scheduledAt" "2024-01-02T03:05:05.000Z")))))))

(test malformed-records-are-refused-with-their-own-reasons
  ;; An unknown kind.
  (is (search "v1 schedule kind"
              (refusal-of :log (lambda () (decode-schedule-record
                                           (json-record "id" "s" "kind" "monthly"
                                                        "title" "t" "prompt" "p"
                                                        "scheduledAt" "2024-01-02T03:05:05.000Z"))))))
  ;; A kind this port has not ported yet says so.
  (is (search "calendar machinery"
              (refusal-of :log (lambda () (decode-schedule-record
                                           (json-record "id" "s" "kind" "daily"
                                                        "title" "t" "prompt" "p"
                                                        "scheduledAt" "2024-01-02T03:05:05.000Z"))))))
  ;; An extra member.
  (is (search "must contain exactly"
              (refusal-of :log (lambda () (decode-schedule-record
                                           (json-record "id" "s" "kind" "at" "title" "t"
                                                        "prompt" "p" "extra" 1
                                                        "scheduledAt" "2024-01-02T03:05:05.000Z"))))))
  ;; A prompt with surrounding whitespace.
  (is (search "already trimmed"
              (refusal-of :log (lambda () (decode-schedule-record
                                           (json-record "id" "s" "kind" "at" "title" "t"
                                                        "prompt" " p "
                                                        "scheduledAt" "2024-01-02T03:05:05.000Z"))))))
  ;; An instant that is not the canonical UTC form.
  (is (search "canonical"
              (refusal-of :log (lambda () (decode-schedule-record
                                           (json-record "id" "s" "kind" "at" "title" "t"
                                                        "prompt" "p"
                                                        "scheduledAt" "2024-01-02T03:05:05+08:00"))))))
  ;; A canonical shape whose calendar fields name no real instant carries the
  ;; other diagnostic: the log says which half refused it.
  (is (search "not a real UTC calendar instant"
              (refusal-of :log (lambda () (decode-schedule-record
                                           (json-record "id" "s" "kind" "at" "title" "t"
                                                        "prompt" "p"
                                                        "scheduledAt" "2024-02-30T03:05:05.000Z"))))))
  ;; An every record below the interval floor.
  (is (search "at least 60"
              (refusal-of :log (lambda () (decode-schedule-record
                                           (json-record "id" "s" "kind" "every" "title" "t"
                                                        "prompt" "p" "everySeconds" 30
                                                        "scheduledAt" "2024-01-02T03:05:05.000Z")))))))

(test a-create-change-carries-its-record
  (let ((change (decode-schedule-change
                 (json-record "version" 1 "operation" "create"
                              "schedule" (json-record "id" "schedule-1" "kind" "after"
                                                      "title" "t" "prompt" "p"
                                                      "afterSeconds" 60
                                                      "scheduledAt" "2024-01-02T03:05:05.000Z")))))
    (is (eq :create (getf change :operation)))
    (is (= 1 (getf change :version)))
    (is (eq :after (getf (getf change :schedule) :kind)))))

(test delete-and-dispatch-changes-carry-only-their-identity
  (let ((delete (decode-schedule-change
                 (json-record "version" 1 "operation" "delete" "id" "schedule-1"))))
    (is (eq :delete (getf delete :operation)))
    (is (equal "schedule-1" (getf delete :id)))
    (is (null (getf delete :accepted-at))))
  (let ((dispatch (decode-schedule-change
                   (json-record "version" 1 "operation" "dispatch" "id" "schedule-1"))))
    (is (eq :dispatch (getf dispatch :operation)))
    (is (null (getf dispatch :accepted-at))))
  (let ((every (decode-schedule-change
                (json-record "version" 1 "operation" "dispatch" "id" "schedule-1"
                             "acceptedAt" "2024-01-02T03:05:05.000Z"))))
    (is (equal "2024-01-02T03:05:05.000Z" (getf every :accepted-at)))))

(test malformed-changes-are-refused
  (is (search "version must be 1"
              (refusal-of :log (lambda () (decode-schedule-change
                                           (json-record "version" 2 "operation" "delete" "id" "s"))))))
  (is (search "operation must be create, delete, or dispatch"
              (refusal-of :log (lambda () (decode-schedule-change
                                           (json-record "version" 1 "operation" "rename" "id" "s"))))))
  (is (search "must contain exactly"
              (refusal-of :log (lambda () (decode-schedule-change
                                           (json-record "version" 1 "operation" "delete"
                                                        "id" "s" "extra" 1))))))
  (is (search "optional acceptedAt only"
              (refusal-of :log (lambda () (decode-schedule-change
                                           (json-record "version" 1 "operation" "dispatch"
                                                        "id" "s" "extra" 1)))))))
