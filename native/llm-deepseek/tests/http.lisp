;;;; http.lisp --- the transport seam and SSE framing

(in-package #:eikonal.harness.native.llm-deepseek/tests)

(in-suite deepseek-suite)

;;; ---------------------------------------------------------------------------
;;; The transport seam
;;; ---------------------------------------------------------------------------

(test response-readers
  (let ((response (list :status 429
                        :headers (list "Retry-After" "2" "content-type" "application/json")
                        :body "{}")))
    (is (= 429 (http-response-status response)))
    (is (string= "{}" (http-response-body response)))
    (is (not (http-response-ok-p response)))
    ;; A header name is matched without regard to case, which is what a gateway
    ;; that spells it differently requires.
    (is (string= "2" (http-response-header response "retry-after")))
    (is (string= "2" (http-response-header response "RETRY-AFTER")))
    (is (string= "application/json" (http-response-header response "content-type")))
    (is (null (http-response-header response "x-absent")))))

(test response-ok-covers-2xx
  (dolist (status '(200 201 204 299))
    (is (http-response-ok-p (list :status status)) "~a is a success" status))
  (dolist (status '(199 300 400 500))
    (is (not (http-response-ok-p (list :status status))) "~a is not" status)))

(test no-transport-refuses
  (is (search "no HTTP transport" (error-text (lambda () (no-http-transport (list)))))))

;;; ---------------------------------------------------------------------------
;;; SSE framing
;;; ---------------------------------------------------------------------------

(defun frames (text) (coerce (parse-sse-frames text) 'list))

(test sse-single-event
  (let ((result (frames (format nil "data: hello~c~c~c~c" #\Newline #\Newline #\Newline #\Newline))))
    (is (= 1 (length result)))
    (is (string= "hello" (sse-frame-data (first result))))
    (is (null (sse-frame-event (first result))))))

(test sse-event-name-and-value-space
  ;; One leading space after the colon is the specification's, and only one.
  (let ((result (frames (format nil "event: message_start~cdata:  x~c~c~c~c"
                                #\Newline #\Newline #\Newline #\Newline #\Newline))))
    (is (string= "message_start" (sse-frame-event (first result))))
    (is (string= " x" (sse-frame-data (first result))))))

(test sse-empty-event-field-declares-no-event
  ;; `event:' with no value is not a declared event name: the parser the original
  ;; uses normalizes it to `undefined', while reading it as "" failed every
  ;; frame's event-type check and refused the whole stream.
  (let ((result (frames (format nil "event:~cdata: x~c~c~c~c"
                                #\Newline #\Newline #\Newline #\Newline #\Newline))))
    (is (= 1 (length result)))
    (is (null (sse-frame-event (first result))))
    (is (string= "x" (sse-frame-data (first result))))))

(test sse-multiple-data-fields-join
  (is (string= (format nil "a~cb" #\Newline)
               (sse-frame-data
                (first (frames (format nil "data: a~cdata: b~c~c~c~c"
                                       #\Newline #\Newline #\Newline #\Newline #\Newline)))))))

(test sse-crlf-and-bare-cr
  ;; All three terminators are accepted, so a gateway writing bare CR does not
  ;; merge two events into one.
  (dolist (eol (list (format nil "~c~c" #\Return #\Newline) (string #\Return) (string #\Newline)))
    (let ((result (frames (format nil "data: a~a~adata: b~a~a" eol eol eol eol))))
      (is (= 2 (length result)))
      (is (string= "a" (sse-frame-data (first result))))
      (is (string= "b" (sse-frame-data (second result)))))))

(test sse-comments-are-skipped
  (is (null (frames (format nil ": keep-alive~c~c~c~c" #\Newline #\Newline #\Newline #\Newline)))))

(test sse-empty-data-does-not-dispatch
  (is (null (frames (format nil "data:~c~c~c~c" #\Newline #\Newline #\Newline #\Newline)))))

(test sse-unterminated-tail-is-dropped
  ;; An event dispatches only on its blank line, which is what makes the caller's
  ;; [DONE] check meaningful: the terminated event is delivered and the tail is
  ;; not, so a provider that dies mid-event loses only its last frame.
  (let ((result (frames (format nil "data: a~c~cdata: b" #\Newline #\Newline))))
    (is (= 1 (length result)))
    (is (string= "a" (sse-frame-data (first result)))))
  (is (= 2 (length (frames (format nil "data: a~c~cdata: b~c~c~c~c"
                                   #\Newline #\Newline #\Newline #\Newline
                                   #\Newline #\Newline))))))

(test sse-byte-order-mark-is-stripped
  (let ((result (frames (format nil "~adata: x~c~c~c~c"
                                (string (code-char #xfeff))
                                #\Newline #\Newline #\Newline #\Newline))))
    (is (= 1 (length result)))
    (is (string= "x" (sse-frame-data (first result))))))

(test sse-event-type-resets-between-events
  ;; The event type buffer is reset at every dispatch, so a second event with no
  ;; `event:` line carries none rather than the previous one's name.
  (let ((result (frames (format nil "event: one~cdata: a~c~c~c~cdata: b~c~c~c~c"
                                #\Newline #\Newline #\Newline #\Newline #\Newline
                                #\Newline #\Newline #\Newline #\Newline))))
    (is (string= "one" (sse-frame-event (first result))))
    (is (null (sse-frame-event (second result))))))

(test sse-frames-survive-arbitrary-splits
  ;; A streamed body arrives in pieces whose boundaries are the socket's and not
  ;; the protocol's: a piece can end inside a line, between the CR and the LF of
  ;; one terminator, or between two `data:' fields of the same frame.  Feeding the
  ;; same body at every split point — and one character at a time — must produce
  ;; exactly the frames the whole-body walk produces.
  (let* ((lf (string #\Newline))
         (crlf (format nil "~c~c" #\Return #\Newline))
         (text (concatenate 'string
                            "event: message" lf
                            "data: {\"a\": 1}" lf
                            "data: 2" lf
                            lf                            ; dispatches the frame
                            ": keep-alive" crlf
                            crlf                          ; a comment dispatches nothing
                            "data: [DONE]" crlf
                            crlf))
         (whole (frames text))
         ;; One frame whose data is two `data:' fields joined by a newline, then the
         ;; sentinel; the comment contributes no frame at all.
         (expected (list (list :event "message" :data (format nil "{\"a\": 1}~a2" lf))
                         (list :event nil :data "[DONE]"))))
    (is (same expected (mapcar (lambda (frame) (list :event (sse-frame-event frame)
                                                    :data (sse-frame-data frame)))
                               whole)))
    (loop for split from 0 to (length text)
          do (let ((pieces '())
                   (scanner (eikonal.harness.native.llm-deepseek::make-sse-scanner)))
               (flet ((collect (frame) (push frame pieces)))
                 (eikonal.harness.native.llm-deepseek::sse-scanner-write scanner (subseq text 0 split) #'collect)
                 (eikonal.harness.native.llm-deepseek::sse-scanner-write scanner (subseq text split) #'collect)
                 (eikonal.harness.native.llm-deepseek::sse-scanner-finish scanner #'collect))
               (is (same whole (nreverse pieces))
                   "split at ~a disagreed with the whole-body walk" split)))
    (let ((pieces '())
          (scanner (eikonal.harness.native.llm-deepseek::make-sse-scanner)))
      (flet ((collect (frame) (push frame pieces)))
        (loop for index from 0 below (length text)
              do (eikonal.harness.native.llm-deepseek::sse-scanner-write scanner (subseq text index (1+ index)) #'collect))
        (eikonal.harness.native.llm-deepseek::sse-scanner-finish scanner #'collect))
      (is (same whole (nreverse pieces))
          "one character at a time disagreed with the whole-body walk"))))
