;;;; redaction.lisp --- credentials at the JSONL writer seam
;;;;
;;;; The writer serializes an event into a fresh value and redacts that value
;;;; before stringifying it.  These cases exercise the seam through the
;;;; backend, so they assert the bytes on disk: a credential in a tool argument
;;;; or tool result is not there, ordinary text still is, and the caller's
;;;; in-memory event is unchanged.
;;;;
;;;; The one case that writes a raw log with an unredacted row simulates a log
;;;; persisted before this pass existed.  Reading it still works and a later
;;;; append is redacted; history is not rewritten, because doing so would
;;;; change offsets and the committed prefix a reader depends on.

(in-package #:eikonal.harness.native.session-persistence-jsonl/tests)

(in-suite jsonl-suite)

;;; ---------------------------------------------------------------------------
;;; Tool events
;;; ---------------------------------------------------------------------------

(defun sd16-tool-result-event (seq call-id text)
  "One `tool/result' event for CALL-ID carrying TEXT."
  (list :type :tool/result
        :seq seq
        :time (1+ seq)
        :surface-op :append
        :data (list :turn 1
                    :step 1
                    :message
                    (eikonal.harness.native.llm:encode-message
                     (eikonal.harness.native.llm:create-tool-result-message
                      call-id (vector (list :type :text :text text)) nil)))))

(defun sd16-assistant-tool-call-event (seq call-id name arguments)
  "One `assistant/message' event requesting CALL-ID with ARGUMENTS."
  (list :type :assistant/message
        :seq seq
        :time (1+ seq)
        :surface-op :append
        :data (list :turn 1
                    :step 1
                    :stream (vector)
                    :message
                    (eikonal.harness.native.llm:encode-message
                     (eikonal.harness.native.llm:create-assistant-message
                      (vector (list :type :tool-call
                                    :id call-id
                                    :name name
                                    :arguments arguments))
                      "mock" "mock")))))

(defun sd16-event-text (event)
  "The text members of EVENT, flattened for an in-memory assertion."
  (with-output-to-string (out)
    (labels ((walk (value)
               (cond ((stringp value) (write-string value out) (write-char #\space out))
                     ((consp value)
                      (loop for (key item) on value by #'cddr
                            do (walk item)))
                     ((and (vectorp value) (not (stringp value)))
                      (loop for item across value do (walk item))))))
      (walk event))))

(defun sd16-raw-event-line (event)
  "EVENT encoded exactly as the format encoder emits it, with no redaction pass."
  (json-stringify
   (eikonal.harness.session.session-format:session-format-catalog-encode-current-event
    eikonal.harness.session.session-format-catalog:+session-format-catalog+
    event)))

;;; ---------------------------------------------------------------------------
;;; Redaction at the writer
;;; ---------------------------------------------------------------------------

(test header-redaction-keeps-the-session-identity-and-redacts-other-members
  (let* ((id "sk-live-0123456789abcdef")
         (header (put-key (meta-header id "/work")
                          :agent-preset (format nil "Bearer ~a" "abcdefghijklmnop")))
         (line (to-header-line header)))
    (is (equal id (getf line :id)))
    (is (equal (format nil "Bearer ~a" +redacted-text+)
               (getf line :agent-preset)))
    (is (equal "/work" (getf line :cwd)))))

(test a-secret-in-a-tool-argument-and-result-is-not-persisted
  (let* ((f (mount-jsonl))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f))
         (id "sd16-redaction")
         (key-secret "sk-live-0123456789abcdef")
         (bearer-secret "abcdefghijklmnop")
         (events (vector
                  (turn-start 0)
                  (sd16-assistant-tool-call-event
                   1 "call-1" "web_fetch"
                   (format nil "{\"apiKey\":\"~a\"}" key-secret))
                  (sd16-tool-result-event
                   2 "call-1"
                   (format nil "Authorization: Bearer ~a~%normal result: 42"
                           bearer-secret))
                  (turn-end 3))))
    (unwind-protect
         (let ((*redaction-secret-values* nil)
               (before (map 'list #'sd16-event-text events)))
           (write-log backend (meta-header id "/work") events)
           (let ((text (file-text (raw-path root "/work" id))))
             (is (not (search key-secret text)))
             (is (not (search bearer-secret text)))
             (is (search "normal result: 42" text))
             (is (search +redacted-text+ text)))
           ;; The in-memory batch still carries the original text, and a later
           ;; read decodes the persisted, redacted row without failing.
           (is (equal before (map 'list #'sd16-event-text events)))
           (is (= 4 (length (read-events-of backend id)))))
      (fixture-dispose f))))

(test a-secret-environment-value-is-redacted-at-the-writer
  (let* ((f (mount-jsonl))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f))
         (id "sd16-env-redaction")
         (environment-name "SD16_TEST_API_TOKEN")
         (secret "sd16-environment-secret-9911"))
    (unwind-protect
         (progn
           (sb-posix:setenv environment-name secret 1)
           (let* ((*redaction-secret-values* :environment)
                  (events (vector
                           (turn-start 0)
                           (sd16-tool-result-event
                            1 "call-1"
                            (format nil "env says ~a; ordinary text stays" secret))
                           (turn-end 2))))
             (write-log backend (meta-header id "/work") events)
             (let ((text (file-text (raw-path root "/work" id))))
               (is (not (search secret text)))
               (is (search "ordinary text stays" text)))))
      (sb-posix:unsetenv environment-name)
      (fixture-dispose f))))

(test a-old-log-still-reads-and-its-next-append-is-redacted
  (let* ((f (mount-jsonl))
         (root (backend-fixture-root f))
         (backend (backend-fixture-backend f))
         (id "sd16-old-log")
         (old-secret "Bearer oldtokenabcdefgh")
         (new-secret "Bearer newtokenabcdefgh")
         (prefix (vector (turn-start 0)
                         (user-message 1 :text old-secret)
                         (turn-end 2))))
    (unwind-protect
         (progn
           ;; An artifact written before the writer seam redacted anything.
           (write-text
            (raw-path root "/work" id)
            (concatenate 'string
                         (json-stringify (to-header-line (meta-header id "/work")))
                         (string #\Newline)
                         (format nil "~{~a~%~}" (map 'list #'sd16-raw-event-line prefix))))
           ;; It still scans and decodes as before.
           (is (= 3 (length (read-events-of backend id))))
           (let ((handle (session-persistence-open backend id :write)))
             (unwind-protect
                  (session-handle-append
                   handle
                   (vector (list :type :feedback/record
                                 :seq 3 :time 4
                                 :data (list :text new-secret))))
               (session-handle-close handle)))
           (let ((text (file-text (raw-path root "/work" id))))
             (is (not (search new-secret text)))
             (is (search +redacted-text+ text)))
           ;; History is not rewritten: the old row still carries its value.
           (let ((text (file-text (raw-path root "/work" id))))
             (is (search old-secret text))))
      (fixture-dispose f))))
