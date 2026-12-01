;;;; summarizer.lisp --- the durable framing and the default one-shot summarizer
;;;;
;;;; Port of the framing cases plus `describe('default one-shot summarizer')' of
;;;; `compaction-basic.spec.ts'.  The original drives a real `LlmRuntime' with a
;;;; scripted adapter; this port mounts the same `llm-runtime' service and
;;;; registers the same kind of adapter, so the summarizer is exercised through
;;;; the LLM seam rather than around it.
;;;;
;;;; Not ported from the original's `default one-shot summarizer' block:
;;;;
;;;;   * `records the model actually dispatched after one-shot stream routing'
;;;;     drives a `llm/stream' waterfall middleware; that middleware seam is
;;;;     EIKONAL.HARNESS.LLM.LLM's tested behavior and is not re-tested here;
;;;;   * `requires complete raw output when a subclass marks one local LLM stream
;;;;     call' is a TypeScript type-level assertion (`expectTypeOf') with no
;;;;     runtime counterpart;
;;;;   * `applies the routed model policy without changing the replayed prefix' is
;;;;     ported in `compactRegion' terms in engine.lisp, where a routed policy is
;;;;     observable end to end.

(in-package #:eikonal.harness.native.compaction-basic/tests)

(in-suite basic-compaction-suite)

;;; ---------------------------------------------------------------------------
;;; The pure framing
;;; ---------------------------------------------------------------------------

(test frame-summary-wraps-blocks-in-the-durable-checkpoint-framing
  (let ((framed (frame-summary (vector (text-block "the summary")))))
    (is (= 3 (length framed)))
    (is (eq :text (content-block-type (aref framed 0))))
    (is (search +checkpoint-preamble+ (getf (aref framed 0) :text)))
    (is (search +summary-open-tag+ (getf (aref framed 0) :text)))
    (is (equal "the summary" (getf (aref framed 1) :text)))
    (is (equal +summary-close-tag+ (getf (aref framed 2) :text)))))

(test the-compaction-instruction-names-every-required-section
  (dolist (section '("## Primary Request and Intent"
                     "## Key Technical Concepts"
                     "## Files and Code"
                     "## Errors and Fixes"
                     "## Pending Jobs"
                     "## Current Work"
                     "## Next Step"
                     "## Critical Context"))
    (is (search section +compaction-instruction+)))
  (is (search "Write concise English engineering prose." +compaction-instruction+))
  (is (search "numeric values, function signatures, and syntax fragments."
              +compaction-instruction+))
  (is (search +summary-open-tag+ +compaction-instruction+)))

;;; ---------------------------------------------------------------------------
;;; The scripted adapter
;;; ---------------------------------------------------------------------------

(defclass scripted-adapter (llm-adapter)
  ((blocks :initarg :blocks :initform (vector) :accessor scripted-blocks)
   (finish :initarg :finish :initform (list :kind :stop) :accessor scripted-finish)
   (usage :initarg :usage :initform nil :accessor scripted-usage)
   (last-options :initform nil :accessor scripted-last-options)
   (window :initarg :window :initform 1000 :accessor scripted-window)))

(defmethod adapter-resolve-model ((adapter scripted-adapter) provider model &optional signal)
  (declare (ignore signal))
  (let ((info (list :provider provider :id model :name model)))
    (if (scripted-window adapter)
        (append info (list :context (list :context-window (scripted-window adapter))))
        info)))

(defmethod adapter-stream ((adapter scripted-adapter) options &key on-chunk)
  (declare (ignore on-chunk))
  (setf (scripted-last-options adapter) options)
  (let ((chunks '()))
    (loop for block across (scripted-blocks adapter)
          for index from 0
          do (push (list :type :block-start :index index
                         :block-type (content-block-type block))
                   chunks)
             (let ((type (content-block-type block)))
               (cond ((eq type :text)
                      (push (list :type :text-delta :index index :text (getf block :text)) chunks))
                     ((eq type :reasoning)
                      (push (list :type :reasoning-delta :index index :text (getf block :text)) chunks))
                     (t (push (list :type :block-end :index index :block block) chunks)))))
    (when (scripted-usage adapter)
      (push (list :type :usage :usage (scripted-usage adapter)) chunks))
    (push (list :type :finish :reason (scripted-finish adapter)) chunks)
    (coerce (nreverse chunks) 'vector)))

(defun summarizer-context (&key blocks finish usage (provider +model+) (window 1000))
  "Mount the LLM seam and register one scripted adapter for PROVIDER.

Answers the injected LLM runtime (what the native summarizer takes as its
constructor-injected argument) and the adapter the case reads."
  (let ((ctx (cordis:make-context)))
    (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx)
    (let ((adapter (make-instance 'scripted-adapter
                                  :blocks (or blocks (vector))
                                  :finish (or finish (list :kind :stop))
                                  :usage usage
                                  :window window)))
      (llm-register-adapter ctx (list provider) adapter)
      (values (host-service ctx 'eikonal.harness.native.llm:llm) adapter))))

(defun prompt-input (text)
  "A minimal replayed prefix carrying one user message of TEXT."
  (list :messages (vector (create-user-message (vector (text-block text))
                                               (list :kind :plugin :plugin "test")))))

(defun summary-config (&optional (provider +model+) (model +model+) (max-tokens 8192))
  "A resolved-config-shaped plist the summarizer reads."
  (list :summarization-provider provider :summarization-model model :max-tokens max-tokens))

;;; ---------------------------------------------------------------------------
;;; The cases
;;; ---------------------------------------------------------------------------

(test uses-configured-model-default-cap-forwards-cancellation-and-keeps-only-safe-text
  (multiple-value-bind (llm adapter)
      (summarizer-context
       :blocks (vector (list :type :reasoning :text "private")
                       (text-block "public summary")
                       (list :type :tool-call :id "unexpected" :name "x" :arguments "{}"))
       :usage (list :input-tokens 12 :output-tokens 3))
    (let* ((session (conversation 1))
           (signal :controller-signal)
           (result (summarize-with-llm llm (summary-config +model+ +model+ 321)
                                       (prompt-input "transcript")
                                       (stub-agent session "fallback") signal))
           (options (scripted-last-options adapter)))
      (is (deep-equal-json (vector (text-block "public summary")) (getf result :summary)))
      (is (= 3 (length (getf result :raw-output))))
      (is (eq t (getf result :llm-stream-call)))
      (is (equal +model+ (getf result :provider)))
      (is (equal +model+ (getf result :model)))
      (is (= 321 (getf result :max-tokens)))
      (is (deep-equal-json (list :input-tokens 12 :output-tokens 3) (getf result :usage)))
      (is (eq signal (getf options :signal)))
      (is (= 321 (getf options :max-tokens)))
      (is (equal "compaction" (getf options :purpose)))
      (let* ((messages (getf options :messages))
             (last (aref messages (1- (length messages)))))
        (is (search "## Primary Request and Intent"
                    (getf (aref (message-content last) 0) :text)))))))

(test replays-the-conversation-prefix-and-appends-the-instruction-as-the-final-message
  (multiple-value-bind (llm adapter)
      (summarizer-context :blocks (vector (text-block "summary")))
    (let* ((tools (vector (list :name "do_thing" :description "d")))
           (system (create-system-message "REPLAYED SYSTEM" "test-plugin"))
           (prefix (create-user-message (vector (text-block "earlier turn"))
                                        (list :kind :plugin :plugin "test")))
           (agent (stub-agent (conversation 1))))
      (summarize-with-llm llm (summary-config) (list :tools tools :messages (vector system prefix)) agent)
      (let ((options (scripted-last-options adapter)))
        (is (deep-equal-json tools (getf options :tools)))
        (let ((messages (getf options :messages)))
          (is (= 3 (length messages)))
          (is (equal :system (message-role (aref messages 0))))
          (is (equal "earlier turn" (getf (aref (message-content (aref messages 1)) 0) :text)))
          (let ((last-text (getf (aref (message-content (aref messages 2)) 0) :text)))
            (is (search "Write concise English engineering prose." last-text))
            (is (search "## Primary Request and Intent" last-text))))))))

(test fails-clearly-when-no-complete-summarization-target-can-be-resolved
  (multiple-value-bind (llm adapter)
      (summarizer-context :blocks (vector (text-block "summary")))
    (declare (ignore adapter))
    (is (eq :no-summarization-target
            (eikonal.harness.native.compaction-basic:compaction-basic-error-code
             (signalled-condition
              (lambda ()
                (summarize-with-llm llm (summary-config "" "")
                                    (prompt-input "history")
                                    (stub-agent (session-create "model-less") nil)))))))))

(test uses-a-complete-agentoptions-target-when-no-durable-route-exists
  (multiple-value-bind (llm adapter)
      (summarizer-context :blocks (vector (text-block "summary")))
    (let* ((session (session-create "headerless-summary"))
           (result (summarize-with-llm llm (summary-config "" "")
                                       (prompt-input "history")
                                       (stub-agent session +model+))))
      (is (equal +model+ (getf result :provider)))
      (is (equal +model+ (getf result :model)))
      (is (equal +model+ (getf (scripted-last-options adapter) :provider))))))

(test rejects-incomplete-agentoptions-targets
  (multiple-value-bind (llm adapter)
      (summarizer-context :blocks (vector (text-block "unused")))
    (declare (ignore adapter))
    (dolist (options (list (list :provider "" :model +model+)
                           (list :provider +model+)
                           (list :provider +model+ :model "")))
      (let ((agent (make-instance 'agent :id "incomplete"
                                         :session (session-create "incomplete")
                                         :inbox nil :ctx nil :options options)))
        (is (signalled-with "no provider/model available for summarization"
                            (lambda ()
                              (summarize-with-llm llm (summary-config "" "")
                                                  (prompt-input "history") agent))))))))

(test rejects-terminal-finish
  (dolist (entry (list (list (list :kind :error :failure (list :message "provider failed" :code "PROVIDER"))
                             "provider failed")
                       (list (list :kind :aborted :failure (list :message "summarization aborted" :code "ABORTED"))
                             "summarization aborted")
                       (list (list :kind :max-tokens)
                             "token cap")))
    (multiple-value-bind (llm adapter)
        (summarizer-context :blocks (vector) :finish (first entry))
      (declare (ignore adapter))
      (is (signalled-with (second entry)
                          (lambda ()
                            (summarize-with-llm llm (summary-config)
                                                (prompt-input "history")
                                                (stub-agent (conversation 1)))))))))

(test rejects-empty-or-reasoning-only-successful-output
  (multiple-value-bind (llm adapter)
      (summarizer-context :blocks (vector (list :type :reasoning :text "private")))
    (declare (ignore adapter))
    (is (signalled-with "no text summary content"
                        (lambda ()
                          (summarize-with-llm llm (summary-config)
                                              (prompt-input "history")
                                              (stub-agent (conversation 1))))))))

(test rejects-image-summary-output
  (let ((image (list :type :image
                     :attachment (list :attachment-id "sha256:x" :media-type "image/png"
                                       :bytes 1 :width 1 :height 1))))
    (multiple-value-bind (llm adapter)
        (summarizer-context :blocks (vector image (text-block "partial summary")))
      (declare (ignore adapter))
      (is (signalled-with "compaction summary cannot contain image output"
                          (lambda ()
                            (summarize-with-llm llm (summary-config)
                                                (prompt-input "history")
                                                (stub-agent (conversation 1)))))))
    (multiple-value-bind (llm adapter)
        (summarizer-context
         :blocks (vector (list :type :tool-result :tool-call-id "summary-tool"
                               :content (vector image))))
      (declare (ignore adapter))
      (is (signalled-with "compaction summary cannot contain image output"
                          (lambda ()
                            (summarize-with-llm llm (summary-config)
                                                (prompt-input "history")
                                                (stub-agent (conversation 1)))))))))
