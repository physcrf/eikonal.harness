;;;; assistant-stream.lisp --- one attempt's framing and accumulation
;;;;
;;;; `assistant-stream.ts' has no spec of its own upstream: the class is exercised
;;;; through the driver, whose `loop.spec' and `cancel.spec' assert on the
;;;; `agent/assistant-stream' frames it publishes.  These cases pin that same frame
;;;; protocol — and the two settlement paths — directly, so the contract is held
;;;; before the driver that wraps it lands.  The drivers' own cases come with them.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun chunk-start (index block-type)
  (list :type :block-start :index index :block-type block-type))

(defun chunk-text (index text)
  (list :type :text-delta :index index :text text))

(defun chunk-end (index block)
  (list :type :block-end :index index :block block))

(defun chunk-usage (input output)
  (list :type :usage :usage (list :input-tokens input :output-tokens output)))

(defun chunk-finish (kind &optional replay-state)
  (let ((chunk (list :type :finish :reason (list :kind kind))))
    (if replay-state (append chunk (list :replay-state replay-state)) chunk)))

(defun attempt-harness (&optional (session-id "attempt-session") (attempt 1)
                                  (turn 2) (step 3))
  "An attempt whose frames are collected, as a plist.

`:ATTEMPT' is the attempt, `:FRAMES' a thunk answering the frames oldest first,
and `:REVISIONS' a thunk answering the revision counter's last value."
  (let ((frames '())
        (revision 0))
    (list :attempt (make-assistant-stream-attempt
                    session-id attempt
                    (lambda () (incf revision))
                    turn step
                    (lambda (frame) (push frame frames)))
          :frames (lambda () (reverse frames))
          :revisions (lambda () revision))))

(defun frames-of (harness)
  (funcall (getf harness :frames)))

(defun frame-types (harness)
  (mapcar (lambda (frame) (getf frame :type)) (frames-of harness)))

(defun chunk-frames (harness)
  (remove-if-not (lambda (frame) (eq (getf frame :type) :chunk)) (frames-of harness)))

;;; ---------------------------------------------------------------------------
;;; The frame protocol
;;; ---------------------------------------------------------------------------

(test publishes-one-dense-attempt-with-monotonic-revisions-and-indices
  (let* ((harness (attempt-harness "live-assistant-attempt" 1))
         (attempt (getf harness :attempt))
         (chunks (list (chunk-start 0 :text)
                       (chunk-text 0 "live")
                       (chunk-end 0 (list :type :text :text "live"))
                       (chunk-usage 4 2)
                       (chunk-finish :stop))))
    (attempt-start attempt)
    (dolist (chunk chunks) (attempt-push attempt chunk))
    (attempt-settle attempt :assistant/message (lambda () 7))
    (let ((frames (frames-of harness)))
      ;; The opening marker comes first and the terminal one last.
      (is (eq :start (getf (first frames) :type)))
      (is (eq :end (getf (car (last frames)) :type)))
      ;; Revisions are dense and ordered across every frame.
      (is (equal (loop for index from 1 to (length frames) collect index)
                 (mapcar (lambda (frame) (getf frame :revision)) frames)))
      ;; Chunk indices are dense in stream order.
      (let ((chunked (chunk-frames harness)))
        (is (equal (loop for index from 0 below (length chunks) collect index)
                   (mapcar (lambda (frame) (getf frame :index)) chunked)))
        ;; Every chunk reached the live frames unchanged.
        (is (equal chunks (mapcar (lambda (frame) (getf frame :chunk)) chunked))))
      ;; The terminal frame's index is the number of chunks, and its outcome names
      ;; the durable settlement it was committed against.
      (is (= (length chunks) (getf (car (last frames)) :index)))
      (is (same (list :kind :committed :event-type :assistant/message :seq 7)
                (getf (car (last frames)) :outcome)))
      ;; The durable stream expands back to those same chunks.
      (is (equal chunks
                 (map 'list (lambda (member) (getf member :chunk))
                      (eikonal.harness.native.llm:expand-assistant-stream (attempt-stream attempt)))))
      (is (attempt-ended-p attempt)))))

(test abandons-the-live-row-when-durable-settlement-is-rejected
  (let* ((harness (attempt-harness "rejected-settlement"))
         (attempt (getf harness :attempt)))
    (attempt-start attempt)
    (attempt-push attempt (chunk-start 0 :text))
    (let ((condition (signalled-condition
                      (lambda ()
                        (attempt-settle attempt :assistant/attempt
                                        (lambda () (error "durable append rejected")))))))
      ;; The append's failure is the caller's to see, and the live row is closed
      ;; first so no consumer is left waiting on a settlement that never came.
      (is (not (null condition)))
      (is (attempt-ended-p attempt))
      (is (same (list :kind :abandoned) (getf (car (last (frames-of harness))) :outcome))))))

(test abandonment-is-terminal-on-its-own
  (let* ((harness (attempt-harness "abandoned-attempt"))
         (attempt (getf harness :attempt)))
    (attempt-start attempt)
    (attempt-abandon attempt)
    (is (attempt-ended-p attempt))
    (is (eq :end (getf (car (last (frames-of harness))) :type)))
    (is (same (list :kind :abandoned) (getf (car (last (frames-of harness))) :outcome)))
    (is (equal (list :start :end) (frame-types harness)))))

;;; ---------------------------------------------------------------------------
;;; The assembly accessors
;;; ---------------------------------------------------------------------------

(test exposes-the-assemblers-own-answers
  (let* ((harness (attempt-harness "assembly-accessors"))
         (attempt (getf harness :attempt)))
    (attempt-start attempt)
    (attempt-push attempt (chunk-start 0 :text))
    (attempt-push attempt (chunk-text 0 "hello"))
    (attempt-push attempt (chunk-end 0 (list :type :text :text "hello")))
    (attempt-push attempt (chunk-usage 9 3))
    (attempt-push attempt (chunk-finish :max-tokens (list :blocks '())))
    ;; Blocks come from the same chunks the live frames carried.
    (is (same (vector (list :type :text :text "hello")) (attempt-blocks attempt)))
    (is (same (list :input-tokens 9 :output-tokens 3) (attempt-usage attempt)))
    (is (same (list :kind :max-tokens) (attempt-finish attempt)))
    (is (same (list :blocks '()) (attempt-replay-state attempt)))
    ;; A closed block is part of the visible prefix too, so an interruption after
    ;; one settles keeps it.
    (is (same (vector (list :type :text :text "hello")) (attempt-interrupted-blocks attempt)))
    ;; The framing identity is the session and the attempt counter.
    (is (equal "assembly-accessors:1" (attempt-id attempt)))
    (is (= 2 (attempt-turn attempt)))
    (is (= 3 (attempt-step attempt)))))

(test an-interrupted-attempt-keeps-its-partial-block-as-the-visible-prefix
  (let* ((harness (attempt-harness "interrupted-attempt"))
         (attempt (getf harness :attempt)))
    (attempt-start attempt)
    (attempt-push attempt (chunk-start 0 :text))
    (attempt-push attempt (chunk-text 0 "half a sen"))
    ;; No block-end arrived: the safe visible prefix is the partial text.
    (is (same (vector (list :type :text :text "half a sen"))
              (attempt-interrupted-blocks attempt)))
    (is (null (attempt-usage attempt)))))

(test a-stream-that-omitted-its-finish-is-read-as-a-stop
  (let* ((harness (attempt-harness "silent-finish"))
         (attempt (getf harness :attempt)))
    (attempt-start attempt)
    (attempt-push attempt (chunk-start 0 :text))
    (is (same (list :kind :stop) (attempt-finish attempt)))
    (is (null (attempt-usage attempt)))))
;;; ---------------------------------------------------------------------------
;;; Frames reach a caller while the call is still in flight
;;; ---------------------------------------------------------------------------
;;;
;;; ON-CHUNK is what makes a live view live: the driver hands the adapter a
;;; callback, the adapter calls it with each chunk as the provider produces it, and
;;; the frame for that chunk is published before the callback returns.  A caller
;;; that draws frames — the editor's panel is one — therefore sees the text grow
;;; while the answer is still being written instead of in one burst at the end.
;;; The adapter below hands its chunks over inside ADAPTER-STREAM, which is where a
;;; streaming transport makes it call back, and records what a frame listener had
;;; already seen at each delivery.

(defclass live-mock-adapter (mock-adapter)
  ((watch :initarg :watch :initform nil :reader live-mock-adapter-watch)
   (delivered-at :initform '() :accessor live-mock-adapter-delivered-at)))

(defmethod eikonal.harness.native.llm:adapter-stream ((adapter live-mock-adapter) options &key on-chunk)
  (push options (mock-adapter-requests adapter))
  (let* ((entry (pop (mock-adapter-script adapter)))
         (chunks (if (functionp entry) (funcall entry options) entry)))
    (unless entry
      (error "LiveMockAdapter: script exhausted"))
    (if (null on-chunk)
        chunks
        ;; The pieces are handed over before this call answers, which is the whole
        ;; difference between a streamed reply and one that arrives at the end.
        (progn
          (loop for chunk across chunks
                do (funcall on-chunk chunk)
                   (let ((watch (live-mock-adapter-watch adapter)))
                     (when watch
                       (push (funcall watch) (live-mock-adapter-delivered-at adapter)))))
          #()))))

(test frames-are-published-while-the-model-call-is-still-in-flight
  (let* ((ctx (plugin-ctx))
         (agent nil)
         (frames 0)
         (adapter (make-instance 'live-mock-adapter
                                 :watch (lambda () frames)
                                 :script (list (vector (chunk-start 0 :text)
                                                       (chunk-text 0 "hi")
                                                       (list :type :finish
                                                             :reason (list :kind :stop)))))))
    (context-on ctx :agent/assistant-stream
                (lambda (payload)
                  (when (and agent (eq agent (getf payload :agent)))
                    (incf frames))))
    (setf agent (plugin-agent ctx "live-frames" adapter))
    (agent-followup agent (user-text "go"))
    (let* ((session (agent-session agent))
           (message (event-of session :assistant/message)))
      ;; Every delivery saw at least one frame already: the frame for the chunk just
      ;; handed over, and for the first chunk the attempt's own start too.  This is
      ;; the whole point — a panel drawing frames sees the text grow while the
      ;; answer is still being written.
      (is (plusp (length (live-mock-adapter-delivered-at adapter))))
      (is (every #'plusp (live-mock-adapter-delivered-at adapter))
          "each chunk was visible as a frame before the call answered")
      ;; And the durable account is still the whole stream: taking the pieces early
      ;; does not replace the attempt's own accumulation.
      (is (some (lambda (chunk)
                  (and (eq (getf chunk :type) :text-delta)
                       (equal "hi" (getf chunk :text))))
                (stream-chunks (getf (event-data message) :stream)))
          "what streamed is what the session committed"))))
