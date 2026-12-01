;;;; assembler.lisp --- incremental chunk-to-message assembly

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defun feed (&rest chunks)
  "A fresh assembler holding CHUNKS, in order."
  (let ((assembler (make-block-assembler)))
    (dolist (chunk chunks) (assembler-push assembler chunk))
    assembler))

(defun start (index block-type)
  (list :type :block-start :index index :block-type block-type))

(defun delta (index text)
  (list :type :text-delta :index index :text text))

(defun end (index block)
  (list :type :block-end :index index :block block))

(defun usage-chunk (input output)
  (list :type :usage :usage (list :input-tokens input :output-tokens output)))

(defun finish-chunk (kind &optional replay-state)
  (let ((chunk (list :type :finish :reason (list :kind kind))))
    (if replay-state (append chunk (list :replay-state replay-state)) chunk)))

;;; ---------------------------------------------------------------------------
;;; Assembly
;;; ---------------------------------------------------------------------------

(test assembles-interleaved-text-reasoning-and-tool-call-deltas
  (let ((assembler (feed (start 0 :reasoning)
                         (list :type :reasoning-delta :index 0 :text "thinking…")
                         (end 0 (list :type :reasoning :text "thinking…"))
                         (start 1 :text)
                         (delta 1 "Hello")
                         (delta 1 " world")
                         (start 2 :tool-call)
                         (list :type :tool-call-delta :index 2 :id "call-1" :name "echo"
                               :arguments-delta "{\"text\":")
                         (list :type :tool-call-delta :index 2 :id "call-1"
                               :arguments-delta "\"hi\"}")
                         (usage-chunk 10 5)
                         (finish-chunk :tool-calls))))
    (is (same (vector (list :type :reasoning :text "thinking…")
                       (list :type :text :text "Hello world")
                       (list :type :tool-call :id "call-1" :name "echo"
                             :arguments "{\"text\":\"hi\"}"))
               (assembler-blocks assembler)))
    (is (same (list :input-tokens 10 :output-tokens 5) (assembler-usage assembler)))
    (is (same (list :kind :tool-calls) (assembler-finish assembler)))
    (is (eq :assistant (message-role (assembler-message assembler))))))

(test records-the-completed-block-from-block-end
  (let ((assembler (feed (start 0 :text)
                         (delta 0 "hi")
                         (end 0 (list :type :text :text "hi")))))
    (is (same (vector (list :type :text :text "hi")) (assembler-blocks assembler)))))

(test tolerates-deltas-without-explicit-block-boundaries
  (let ((assembler (feed (delta 0 "implicit"))))
    (is (same (vector (list :type :text :text "implicit")) (assembler-blocks assembler)))
    (is (same (list :kind :stop) (assembler-finish assembler)))))

(test answers-no-usage-when-no-usage-chunk-arrived
  (is (null (assembler-usage (feed (delta 0 "no usage"))))))

(test reuses-an-existing-partial-when-the-index-is-tracked
  ;; block-start creates the partial and block-end must find it rather than
  ;; replacing it, which is the branch that keeps the accumulated text.
  (let ((assembler (feed (start 0 :text)
                         (delta 0 "hi")
                         (end 0 (list :type :text :text "hi")))))
    (is (same (vector (list :type :text :text "hi")) (assembler-blocks assembler)))))

(test signals-when-an-open-block-tag-cannot-be-assembled
  ;; A declaration-merged block kind this build cannot build from deltas, opened
  ;; without its required block-end.
  (let ((assembler (feed (start 0 :video))))
    (is (search "cannot assemble incomplete block of type"
                (error-text (lambda () (assembler-blocks assembler)))))
    (is (search "VIDEO" (error-text (lambda () (assembler-blocks assembler)))))))

(test signals-when-the-order-and-the-partial-map-disagree
  ;; The invariant the original's mustGet asserts, forced by corrupting the
  ;; structures from outside.
  (let ((assembler (make-block-assembler)))
    (vector-push-extend 99 (eikonal.harness.native.llm::%assembler-order assembler))
    (is (search "BlockAssembler invariant violated"
                (error-text (lambda () (assembler-blocks assembler)))))))

(test ignores-a-duplicate-block-start-for-the-same-index
  (let ((assembler (feed (start 0 :text)
                         (delta 0 "one")
                         (start 0 :text)
                         (delta 0 " two")
                         (end 0 (list :type :text :text "one two")))))
    (is (same (vector (list :type :text :text "one two")) (assembler-blocks assembler)))))

(test ignores-tool-call-delta-stragglers-after-block-end
  (let ((assembler (feed (start 0 :tool-call)
                         (list :type :tool-call-delta :index 0 :id "c1" :name "echo"
                               :arguments-delta "{}")
                         (end 0 (list :type :tool-call :id "c1" :name "echo" :arguments "{}"))
                         (list :type :tool-call-delta :index 0 :id "c1" :name "evil"
                               :arguments-delta "oops"))))
    (is (same (vector (list :type :tool-call :id "c1" :name "echo" :arguments "{}"))
               (assembler-blocks assembler)))))

(test assembles-a-tool-call-with-the-generated-id-fallback
  ;; No id and no name were supplied, so the index names the call and the name is
  ;; empty rather than absent.
  (let ((assembler (feed (list :type :tool-call-delta :index 0 :arguments-delta "{}"))))
    (is (same (vector (list :type :tool-call :id "call-0" :name "" :arguments "{}"))
               (assembler-blocks assembler)))))

(test the-first-block-end-wins
  (let ((assembler (feed (end 0 (list :type :reasoning :text "first"))
                         (end 0 (list :type :text :text "second")))))
    (is (same (vector (list :type :reasoning :text "first")) (assembler-blocks assembler)))))

(test push-rejects-a-chunk-outside-the-closed-union
  (is (search "unreachable variant in BlockAssembler.push"
              (error-text (lambda () (assembler-push (make-block-assembler)
                                                     (list :type :rogue-chunk)))))))

;;; ---------------------------------------------------------------------------
;;; Replay metadata
;;; ---------------------------------------------------------------------------

(defparameter +replay-response+ (list :response-id "resp-1"))

(test prunes-per-block-replay-entries-with-the-tool-calls-max-tokens-drops
  (let ((assembler (feed (end 0 (list :type :text :text "lead"))
                         (end 1 (list :type :tool-call :id "c1" :name "echo"
                                      :arguments "{\"text\":"))
                         (end 2 (list :type :reasoning :text "tail"))
                         (finish-chunk :max-tokens
                                       (list :response +replay-response+
                                             :blocks (vector "meta-0" "meta-1" "meta-2"))))))
    (is (same (vector (list :type :text :text "lead")
                       (list :type :reasoning :text "tail"))
               (assembler-blocks assembler)))
    (is (same (list :response +replay-response+ :blocks (vector "meta-0" "meta-2"))
               (assembler-replay-state assembler)))))

(test omits-replay-metadata-whose-entries-misalign-with-the-blocks
  (let ((assembler (feed (end 0 (list :type :text :text "one"))
                         (end 1 (list :type :text :text "two"))
                         (finish-chunk :stop (list :response +replay-response+
                                                   :blocks (vector "meta-0"))))))
    (is (= 2 (length (assembler-blocks assembler))))
    (is (null (assembler-replay-state assembler)))))

(test passes-replay-metadata-through-unchanged-when-nothing-is-dropped
  (let* ((replay (list :response +replay-response+ :blocks (vector "meta-0" "meta-1")))
         (assembler (feed (end 0 (list :type :text :text "partial"))
                          (end 1 (list :type :tool-call :id "c1" :name "echo" :arguments "{}"))
                          (finish-chunk :tool-calls replay))))
    (is (eq replay (assembler-replay-state assembler)))))

(test keeps-a-max-tokens-replay-state-with-no-per-block-entries
  (let* ((replay (list :response +replay-response+))
         (assembler (feed (end 0 (list :type :text :text "partial"))
                          (end 1 (list :type :tool-call :id "c1" :name "echo"
                                       :arguments "{\"text\":"))
                          (finish-chunk :max-tokens replay))))
    (is (same (vector (list :type :text :text "partial")) (assembler-blocks assembler)))
    (is (eq replay (assembler-replay-state assembler)))))

(test keeps-a-text-only-max-tokens-response-intact
  (let* ((replay (list :response +replay-response+ :blocks (vector "meta-0")))
         (assembler (feed (end 0 (list :type :text :text "partial"))
                          (finish-chunk :max-tokens replay))))
    (is (same (vector (list :type :text :text "partial")) (assembler-blocks assembler)))
    (is (eq replay (assembler-replay-state assembler)))))

;;; ---------------------------------------------------------------------------
;;; The interrupted prefix
;;; ---------------------------------------------------------------------------

(test interrupted-blocks-keep-closed-and-open-text-and-reasoning
  (let ((assembler (feed (start 0 :reasoning)
                         (list :type :reasoning-delta :index 0 :text "planning")
                         (end 0 (list :type :reasoning :text "planning"))
                         (start 1 :text)
                         (delta 1 "half an ans"))))
    (is (same (vector (list :type :reasoning :text "planning")
                       (list :type :text :text "half an ans"))
               (assembler-interrupted-blocks assembler)))))

(test interrupted-blocks-drop-tool-calls-whether-open-or-closed
  (let ((assembler (feed (start 0 :text)
                         (delta 0 "calling")
                         (end 0 (list :type :text :text "calling"))
                         (start 1 :tool-call)
                         (list :type :tool-call-delta :index 1 :id "c1" :name "read"
                               :arguments-delta "{\"a\":1}")
                         (end 1 (list :type :tool-call :id "c1" :name "read"
                                      :arguments "{\"a\":1}"))
                         (start 2 :tool-call)
                         (list :type :tool-call-delta :index 2 :id "c2" :name "read"
                               :arguments-delta "{\"pa"))))
    (is (same (vector (list :type :text :text "calling"))
               (assembler-interrupted-blocks assembler)))))

(test interrupted-blocks-drop-blank-text-and-unknown-open-tags
  (let ((assembler (feed (start 0 :text)
                         (delta 0 (format nil "  ~%"))
                         (start 1 :mystery)
                         (start 2 :reasoning))))
    (is (= 0 (length (assembler-interrupted-blocks assembler))))))
