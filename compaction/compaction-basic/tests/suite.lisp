;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of the four specs of `compaction-basic/tests'.  The helper vocabulary
;;;; mirrors the original's `compaction-basic.spec.ts' fixtures: a `conversation'
;;;; of closed turns plus one open turn, a `toolConversation', a minimal agent
;;;; context, and a stub summarizer.  One fixture is substituted:
;;;;
;;;;   * the token meter is a STUB-TOKEN-METER here, not `@deepseek-ai/dsh-token-meter',
;;;;     which is not ported.  It prices a derived message at one token per four
;;;;     characters, which is enough for every selection, retention, and shrink
;;;;     decision these cases exercise.  Cases that pinned the real meter's replay
;;;;     fold, its route-priced image pricing, or its baseline accounting are not
;;;;     ported and are listed in each file's header.

(in-package #:eikonal.harness.compaction.compaction-basic/tests)

(def-suite basic-compaction-suite
  :description "The replay-aware basic compaction backend: configuration, the default summarizer, retention selection, the compaction transaction, and the engine policy.")

(in-suite basic-compaction-suite)

(defparameter +model+ "test-model"
  "The routed model id the fixtures log and price against.")

;;; ---------------------------------------------------------------------------
;;; Assertions and failure readers
;;; ---------------------------------------------------------------------------

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it signalled none."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun signalled-with (fragment thunk)
  "Call THUNK and answer whether the condition it signalled names FRAGMENT."
  (let ((condition (signalled-condition thunk)))
    (and condition
         (search fragment (princ-to-string condition))
         t)))

(defun signals-code-p (code thunk)
  "Call THUNK and answer whether it signalled a COMPACTION-BASIC-ERROR with CODE."
  (let ((condition (signalled-condition thunk)))
    (and (typep condition 'compaction-basic-error)
         (eq (eikonal.harness.compaction.compaction-basic:compaction-basic-error-code condition) code))))

;;; ---------------------------------------------------------------------------
;;; Content blocks, messages, and appends
;;; ---------------------------------------------------------------------------

(defun text-block (text)
  "One text content block holding TEXT."
  (list :type :text :text text))

(defun tool-call-block (id name)
  "One tool-call content block for ID, calling NAME with empty arguments."
  (list :type :tool-call :id id :name name :arguments "{}"))

(defun append-user (session content &optional source)
  "Append one user-role message over CONTENT to SESSION on the surface."
  (session-append session :user/message
                  (create-user-message content (or source (list :kind :user)))
                  :surface-op :append))

(defun append-assistant (session content &optional (turn 1) (step 1))
  "Append one assistant message carrying CONTENT to SESSION on the surface."
  (session-append session :assistant/message
                  (list :turn turn :step step :stream (vector)
                        :message (create-assistant-message content +model+ +model+))
                  :surface-op :append))

(defun append-tool-result (session call-id content &optional (turn 1) (step 1))
  "Append one tool result for CALL-ID to SESSION on the surface."
  (session-append session :tool/result
                  (list :turn turn :step step
                        :message (create-user-message content (list :kind :tool :call-id call-id)))
                  :surface-op :append))

(defun append-header (session &optional (provider +model+) (model +model+))
  "Append one request header routing PROVIDER/MODEL to SESSION."
  (session-append session :request/header
                  (list :header (list :config (list :provider provider :model model))
                        :reason :initial)))

;;; ---------------------------------------------------------------------------
;;; Sessions
;;; ---------------------------------------------------------------------------

(defun conversation (turns &optional text system)
  "Closed two-message turns followed by one open turn.

A SYSTEM text puts a `system/message' at surface node 0 before turn 1's user
message."
  (let ((session (session-create (format nil "conversation-~d" turns)))
        (body (or text (make-string 319 :initial-element #\x))))
    (loop for turn from 1 to turns
          do (session-append session :turn/start (list :turn turn))
             (when (and (= turn 1) system)
               (session-append session :system/message
                               (list :turn turn :step 1
                                     :message (create-system-message system "test-plugin"))
                               :surface-op :append))
             (append-user session
                          (vector (text-block (format nil "~a user ~d" body turn))))
             (session-append session :step/start (list :turn turn :step 1))
             (when (= turn 1) (append-header session))
             (append-assistant session (vector (text-block (format nil "~a assistant ~d" body turn)))
                               turn 1)
             (session-append session :step/end (list :turn turn :step 1))
             (session-append session :turn/end (list :turn turn :reason (list :kind :completed))))
    (session-append session :turn/start (list :turn (1+ turns)))
    session))

(defun tool-conversation ()
  "Three closed routed tool steps followed by one open turn."
  (let ((session (session-create "tools")))
    (loop for turn from 1 to 3
          do (session-append session :turn/start (list :turn turn))
             (append-user session
                          (vector (text-block (make-string 3000 :initial-element #\y))))
             (session-append session :step/start (list :turn turn :step 1))
             (when (= turn 1) (append-header session))
             (append-assistant session
                               (vector (text-block (make-string 3000 :initial-element #\z))
                                       (tool-call-block (format nil "call-~d" turn) "read"))
                               turn 1)
             (session-append session :tool/call
                             (list :turn turn :step 1
                                   :call-id (format nil "call-~d" turn)
                                   :name "read" :arguments "{}"))
             (append-tool-result session (format nil "call-~d" turn)
                                 (vector (text-block (make-string 3000 :initial-element #\w)))
                                 turn 1)
             (session-append session :step/end (list :turn turn :step 1))
             (session-append session :turn/end (list :turn turn :reason (list :kind :completed))))
    (session-append session :turn/start (list :turn 4))
    session))

(defun stub-agent (session &optional (model +model+))
  "The minimum agent the backend reads: a session and routing options."
  (make-instance 'agent :id "test-agent" :session session
                        :inbox nil :ctx nil
                        :options (if model (list :provider model :model model) '())))

;;; ---------------------------------------------------------------------------
;;; The substituted token meter
;;; ---------------------------------------------------------------------------

(defun %blocks-char-count (blocks)
  "Every text character in BLOCKS, recursing into tool-result content."
  (loop for block across (coerce blocks 'vector)
        sum (case (content-block-type block)
              (:text (length (getf block :text)))
              (:tool-result (%blocks-char-count (getf block :content)))
              (otherwise 0))))

(defun %message-price (message)
  "One message's stub token price: one token per four characters, at least one."
  (max 1 (ceiling (%blocks-char-count (message-content message)) 4)))

(defclass stub-token-meter (token-meter)
  ()
  (:documentation
   "The port's stand-in for `@deepseek-ai/dsh-token-meter'.  It prices a derived
message at one token per four characters, which is enough to exercise every
selection, retention, and shrink decision the ported cases make."))

(defmethod token-meter-measure ((meter stub-token-meter) session)
  (let* ((nodes (surface-manager-nodes (session-surface session)))
         (priced (map 'vector
                      (lambda (seq)
                        (make-token-measurement-node
                         seq (%message-price (session-derive-event-message session (session-at session seq)))))
                      nodes)))
    (make-token-measurement priced
                            (reduce #'+ priced
                                    :key #'token-measurement-node-tokens
                                    :initial-value 0))))

(defmethod token-meter-estimate-message ((meter stub-token-meter) message)
  (%message-price message))

(defun stub-meter ()
  "One fresh stub meter, owned by a private context it registers on."
  (make-instance 'stub-token-meter :ctx (cordis:make-context)))

;;; ---------------------------------------------------------------------------
;;; One summarizer hook for the region cases
;;; ---------------------------------------------------------------------------

(defun stub-summarize (summary)
  "A summarize hook answering SUMMARY with a fixed provider/model envelope."
  (lambda (input agent signal)
    (declare (ignore input agent signal))
    (list :summary summary :provider "summary-provider" :model "summary-model"
          :max-tokens 123)))

(defun no-recovery (condition agent seqs signal)
  "A recover hook that makes no progress, so the summarizer's failure propagates."
  (declare (ignore condition agent seqs signal))
  nil)

(defun region-dependencies (&key (summary (vector (text-block "small checkpoint"))))
  "The dependencies plist a region transaction is run with."
  (list :meter (stub-meter)
        :summarize (stub-summarize summary)
        :recover #'no-recovery))

;;; ---------------------------------------------------------------------------
;;; Reading a surface back
;;; ---------------------------------------------------------------------------

(defun events-of-type (session type)
  "Every event of TYPE in SESSION's log, in log order."
  (loop for event across (session-events session)
        when (eq (event-type event) type)
          collect event))

(defun last-event-of-type (session type)
  "The last event of TYPE in SESSION's log, or NIL."
  (car (last (events-of-type session type))))

(defun surface-nodes (session)
  "SESSION's current surface nodes, as a list."
  (coerce (surface-manager-nodes (session-surface session)) 'list))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'basic-compaction-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness basic compaction backend Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness basic compaction backend test suite failed."))
    passed))