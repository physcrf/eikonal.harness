;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; The pure folds are driven with hand-built session events and projection
;;;; states; the service case mounts the session store, the projection registry,
;;;; and the meter, and measures a live session's durable tail.

(in-package #:eikonal.harness.native.token-meter/tests)

(def-suite token-meter-suite
  :description "The token meter: the fixed estimator, the surface plan/commit, route pricing, the three units, and the service.")

(in-suite token-meter-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin &optional config)
  "Mount PLUGIN under CTX through the native host, answering its scope fiber."
  (eikonal.harness.util.test-support:mount-test-plugin ctx plugin config))

(defun signals-p (thunk)
  "Whether THUNK signalled an error at all."
  (handler-case (progn (funcall thunk) nil)
    (error () t)))

(defun error-text (thunk)
  "The text THUNK signals, or NIL when it returns instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) (princ-to-string condition))))

(defun store-of (ctx) (context-get ctx +sessions-service-name+))

(defun mount-token-meter (ctx &key llm config)
  "Construct the native meter over CTX's registry and mount it under the seam key.

The adapter's `:provide' mapping is what a compaction consumer resolves, so the
meter is reached through HOST-SERVICE exactly as a hosted composition reads it."
  (let* ((service (make-token-meter-service
                   :context ctx
                   :registry (host-service ctx +session-projections-service-name+)
                   :llm llm
                   :configuration
                   (eikonal.harness.native.token-meter:make-token-meter-config
                    config)))
         (fiber (eikonal.harness.util.test-support:mount-test-plugin ctx 'native-context-plugin (list :services (list service)
                       :provide (list (cons (service-name service)
                                            +token-meter-service-name+))))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    service))

(defun meter-of (ctx)
  "CTX's mounted meter, read the way a hosted composition reads it."
  (host-service ctx +token-meter-service-name+))

(defclass priced-image-adapter (llm-adapter)
  ()
  (:documentation
   "A route adapter that declares one fixed image request price.

The meter is expected to read this through the llm runtime instance it was
constructed with, so registering it here is what makes route pricing observable
at the service boundary."))

(defmethod adapter-image-request-pricing
    ((adapter priced-image-adapter) provider model)
  (declare (ignore adapter provider model))
  (list :price-images
        (lambda (images)
          (declare (ignore images))
          (vector (list :visual-tokens 100 :text "handle")))))

(defun text-block (text)
  (list :type :text :text text))

(defun surface-event (type seq data &optional op)
  "One hand-built surface event, which the pure folds read as a plist."
  (append (list :type type :seq seq :time 100 :data data)
          (when op (list :surface-op op))))

(defun user-event (seq text)
  (surface-event :user/message seq
                 (create-user-message (vector (text-block text)) (list :kind :user))
                 :append))

(defun system-event (seq text)
  (surface-event :system/message seq
                 (list :message (create-system-message text "test"))
                 :append))

(defun usage (input output &optional cache-read cache-write)
  (append (list :input-tokens input :output-tokens output)
          (when cache-read (list :cache-read-tokens cache-read))
          (when cache-write (list :cache-write-tokens cache-write))))

(defun apply-definition (definition state event)
  "Feed one event to DEFINITION's fold."
  (funcall (projection-definition-apply definition)
           state (decode-event event)))

(defun init-definition (definition)
  (funcall (projection-definition-init definition) nil 0))

;;; ---------------------------------------------------------------------------
;;; The estimator
;;; ---------------------------------------------------------------------------

(test the-estimator-prices-text-and-structure
  "Text density, per-block overhead, and role framing are the calibrated units."
  (is (= (+ (estimate-text-tokens "abcd") +block-overhead+)
         (estimate-content (vector (text-block "abcd")))))
  (is (= (+ (estimate-text-tokens "abcde") +block-overhead+)
         (estimate-content (vector (text-block "abcde")))))
  (is (= (+ +tool-call-overhead+ (estimate-text-tokens "tool"))
         (estimate-content (vector (list :type :tool-call :name "tool" :arguments "{}")))))
  (is (= (+ (+ (estimate-text-tokens "abcd") +block-overhead+) +block-overhead+)
         (estimate-content (vector (list :type :tool-result
                                         :content (vector (text-block "abcd")))))))
  (let ((image (list :type :image :attachment (list :attachment-id "sha256:x"))))
    (is (= (+ +block-overhead+ (estimate-text-tokens (json-stringify image)))
           (estimate-structural-block image))))
  (is (= (+ (estimate-text-tokens "abcd") +block-overhead+ +role-overhead+)
         (estimate-message (create-user-message (vector (text-block "abcd"))
                                                (list :kind :user))))))

(test the-estimator-prices-tools-and-system-prompts
  "A system message prices by text density plus its own framing; tools by schema."
  (is (= 0 (estimate-system-message (create-system-message "" "test"))))
  (is (= (+ (estimate-text-tokens "abcd") +system-role-overhead+)
         (estimate-system-message (create-system-message "abcd" "test"))))
  (is (= 0 (estimate-tools-tokens nil)))
  (is (= 0 (estimate-tools-tokens (list :tools #()))))
  (let* ((tools (vector (list :name "t")))
         (expected (+ +tool-schema-overhead+
                      (ceiling (* +tool-schema-density-hundredths+
                                  (estimate-text-tokens (json-stringify tools)))
                               100))))
    (is (= expected (estimate-tools-tokens (list :tools tools))))))

;;; ---------------------------------------------------------------------------
;;; Plan and commit
;;; ---------------------------------------------------------------------------

(test plan-and-commit-append-then-replace
  "A plan prices the event; the commit appends or splices the priced surface."
  (let* ((empty #())
         (plan (plan-surface-tokens empty (user-event 0 "abcd")))
         (nodes (commit-surface-tokens empty plan)))
    (is (eq :append (getf plan :target)))
    (is (= (estimate-message (create-user-message (vector (text-block "abcd"))
                                                  (list :kind :user)))
           (getf plan :delta-tokens)))
    (is (= 1 (length nodes)))
    (is (= (getf plan :delta-tokens)
           (meter-surface-node-heuristic-tokens (aref nodes 0))))
    (let* ((replacement (surface-event :user/message 1 (create-user-message
                                                         (vector (text-block "one two three four five"))
                                                         (list :kind :user))
                                       (list :start-seq 0 :end-seq 0)))
           (replace-plan (plan-surface-tokens nodes replacement))
           (replaced (commit-surface-tokens nodes replace-plan)))
      (is (= 1 (length replaced)))
      (is (= (estimate-message (create-user-message
                                (vector (text-block "one two three four five"))
                                (list :kind :user)))
             (meter-surface-node-heuristic-tokens (aref replaced 0))))
      ;; The delta replaces the shadowed node's price.
      (is (= (- (getf replace-plan :tokens) (getf plan :tokens))
             (getf replace-plan :delta-tokens))))))

(test a-replacement-with-an-absent-range-is-refused
  (let ((nodes (vector (make-meter-surface-node :seq 0 :heuristic-tokens 5))))
    ;; The message, not merely "some error": a refusal that fires for the wrong
    ;; reason is what a `signals-p' assertion cannot tell apart.
    (is (search "invalid current range"
                (error-text
                 (lambda ()
                   (plan-surface-tokens nodes
                                        (surface-event :user/message 1
                                                       (create-user-message (vector (text-block "x"))
                                                                            (list :kind :user))
                                                       (list :start-seq 9 :end-seq 9)))))))))

;;; ---------------------------------------------------------------------------
;;; Route pricing
;;; ---------------------------------------------------------------------------

(test route-pricing-keeps-the-heuristic-without-a-route
  (let* ((image (list :type :image :attachment (list :attachment-id "sha256:x")))
         (node (make-meter-surface-node :seq 0 :heuristic-tokens 20
                                        :image-structural-tokens (estimate-structural-block image)
                                        :images (vector image)))
         (priced (price-surface (vector node) nil nil)))
    (is (= 20 (getf priced :surface-tokens)))
    (is (= 20 (getf (aref (getf priced :nodes) 0) :tokens)))))

(test route-pricing-replaces-image-and-file-heuristics
  (let* ((image (list :type :image :attachment (list :attachment-id "sha256:x")))
         (file (list :type :file :attachment (list :attachment-id "sha256:f")))
         (image-structural (estimate-structural-block image))
         (file-structural (estimate-structural-block file))
         (node (make-meter-surface-node :seq 0 :heuristic-tokens 40
                                        :image-structural-tokens image-structural
                                        :file-structural-tokens file-structural
                                        :images (vector image)
                                        :files (vector (getf file :attachment))))
         (pricing (list :price-images (lambda (images)
                                        (is (= 1 (length images)))
                                        (vector (list :visual-tokens 100 :text "handle")))))
         (priced (price-surface (vector node) pricing
                                (lambda (ref) (declare (ignore ref)) "file-handle")))
         (expected (+ 40 (- image-structural) 100 +block-overhead+
                      (estimate-text-tokens "handle")
                      (- file-structural) +block-overhead+
                      (estimate-text-tokens "file-handle"))))
    (is (= expected (getf priced :surface-tokens)))
    (is (= expected (getf (aref (getf priced :nodes) 0) :tokens)))
    ;; The heuristic price is still reported beside the route price.
    (is (= 40 (getf (aref (getf priced :nodes) 0) :heuristic-tokens)))))

(test route-pricing-refuses-a-mismatched-image-answer
  (let* ((image (list :type :image :attachment (list :attachment-id "sha256:x")))
         (node (make-meter-surface-node :seq 0 :heuristic-tokens 20
                                        :images (vector image)))
         (pricing (list :price-images (lambda (images)
                                        (declare (ignore images))
                                        #()))))
    (is (search "answered 0 prices for 1 occurrences"
                (error-text (lambda () (price-surface (vector node) pricing nil)))))))

;;; ---------------------------------------------------------------------------
;;; The pressure fold
;;; ---------------------------------------------------------------------------

(test the-pressure-fold-arms-and-consumes-a-shadow-price
  "A metering event arms a claim; the adjacent replacement consumes it."
  (let* ((summary (list :type :compaction/summary :seq 0 :time 1
                        :data (list :shadowed-range (list :start 1 :end 2)
                                    :shadowed-token-count 30)))
         (armed (fold-surface-projection nil summary))
         (claim (getf armed :claim)))
    (is (= 1 (getf claim :start)))
    (is (= 2 (getf claim :end)))
    (is (= 30 (getf claim :tokens)))
    (let ((append (fold-surface-projection claim (user-event 3 "abcd"))))
      (is (= (estimate-message (create-user-message (vector (text-block "abcd"))
                                                    (list :kind :user)))
             (getf append :delta-tokens)))
      (is (null (getf append :claim))))
    (let* ((replacement (surface-event :user/message 3
                                       (create-user-message (vector (text-block "abcd"))
                                                            (list :kind :user))
                                       (list :start-seq 1 :end-seq 2)))
           (consumed (fold-surface-projection claim replacement)))
      (is (= (- (estimate-message (create-user-message (vector (text-block "abcd"))
                                                       (list :kind :user)))
                30)
             (getf consumed :delta-tokens)))
      (is (null (getf consumed :claim))))))

(test the-pressure-fold-folds-neutrally-without-a-claim-and-refuses-a-mismatch
  (let ((replacement (surface-event :user/message 3
                                    (create-user-message (vector (text-block "abcd"))
                                                         (list :kind :user))
                                    (list :start-seq 1 :end-seq 2))))
    (is (zerop (getf (fold-surface-projection nil replacement) :delta-tokens)))
    (is (search "no adjacent shadow price"
                (error-text
                 (lambda ()
                   (fold-surface-projection (make-shadow-price-claim 4 5 30) replacement)))))))

;;; ---------------------------------------------------------------------------
;;; The projection units
;;; ---------------------------------------------------------------------------

(test the-token-usage-unit-accumulates-and-replaces-one-attempt
  (let* ((state (init-definition +token-usage-projection-definition+))
         (first (apply-definition +token-usage-projection-definition+ state
                                  (list :type :assistant/message :seq 0 :time 1
                                        :data (list :turn 1 :step 1
                                                    :usage (usage 10 5 3 2))))))
    (is (= 10 (getf (getf first :totals) :uncached-input-tokens)))
    (is (= 5 (getf (getf first :totals) :output-tokens)))
    (is (= 3 (getf (getf first :totals) :cache-read-tokens)))
    ;; The same attempt with the same buckets changes nothing.
    (is (eq first (apply-definition +token-usage-projection-definition+ first
                                    (list :type :assistant/message :seq 1 :time 2
                                          :data (list :turn 1 :step 1
                                                      :usage (usage 10 5 3 2))))))
    ;; A retried attempt replaces the sample rather than adding to it.
    (let ((replaced (apply-definition +token-usage-projection-definition+ first
                                      (list :type :assistant/message :seq 2 :time 3
                                            :data (list :turn 1 :step 1
                                                        :usage (usage 20 7 3 2))))))
      (is (= 20 (getf (getf replaced :totals) :uncached-input-tokens)))
      (is (= 7 (getf (getf replaced :totals) :output-tokens))))
    ;; `llm/retry-started' closes the replacement slot.
    (let ((cleared (apply-definition +token-usage-projection-definition+ first
                                     (list :type :llm/retry-started :seq 3 :time 4
                                           :data (list :turn 1 :step 1)))))
      (is (eq 'null (getf cleared :last))))))

(test the-context-pressure-unit-projects-the-next-request
  "The wire view pairs the sample with the projection and the newest capacity."
  (let* ((state (init-definition +context-pressure-projection-definition+))
         (with-window (apply-definition +context-pressure-projection-definition+ state
                                        (list :type :request/context :seq 0 :time 1
                                              :data (list :context-window 1000))))
         (sampled (apply-definition +context-pressure-projection-definition+ with-window
                                    (list :type :assistant/message :seq 1 :time 2
                                          :data (list :turn 1 :step 1
                                                      :usage (usage 200 20 50))))))
    (is (= 1000 (getf sampled :context-window)))
    (is (= 250 (getf sampled :pressure-tokens)))
    (let* ((grown (apply-definition +context-pressure-projection-definition+ sampled
                                    (user-event 2 "abcd")))
           (view (funcall (projection-definition-wire-view
                           +context-pressure-projection-definition+)
                          grown)))
      (is (= 250 (getf view :pressure-tokens)))
      (is (= 1000 (getf view :context-window)))
      (is (= (+ 250 (estimate-message
                     (create-user-message (vector (text-block "abcd"))
                                          (list :kind :user))))
             (getf view :projected-tokens))))))

(test the-breakdown-unit-classifies-system-and-messages
  (let* ((state (init-definition +context-breakdown-projection-definition+))
         (system (apply-definition +context-breakdown-projection-definition+ state
                                   (system-event 0 "abcd")))
         (message (apply-definition +context-breakdown-projection-definition+
                                    system (user-event 1 "abcd")))
         (breakdown (getf message :breakdown)))
    (is (= (estimate-system-message (create-system-message "abcd" "test"))
           (getf breakdown :system-tokens)))
    (is (= (estimate-message (create-user-message (vector (text-block "abcd"))
                                                  (list :kind :user)))
           (getf breakdown :message-tokens)))
    (is (= 0 (getf breakdown :tools-tokens)))))

;;; ---------------------------------------------------------------------------
;;; Per-turn accounting
;;; ---------------------------------------------------------------------------

(defun turn-events (&key (usage (usage 10 5 0 0)) (end t))
  (append (list (list :type :turn/start :seq 0 :time 1 :data (list :turn 1))
                (list :type :step/start :seq 1 :time 2 :data (list :turn 1 :step 1)))
          (when usage
            (list (list :type :assistant/message :seq 2 :time 3
                        :data (list :turn 1 :step 1 :usage usage
                                    :message (create-assistant-message
                                              (vector (text-block "ok")) "p" "m")))))
          (list (list :type :step/end :seq 3 :time 4 :data (list :turn 1 :step 1)))
          (when end
            (list (list :type :turn/end :seq 4 :time 5
                        :data (list :turn 1 :reason (list :kind :completed)))))))

(test turn-usage-derives-an-exact-turn
  (let ((usage (derive-turn-token-usage (coerce (turn-events) 'vector))))
    (is (not (null usage)))
    (is (= 10 (getf usage :uncached-input-tokens)))
    (is (= 5 (getf usage :output-tokens)))
    (is (= 15 (getf usage :total-tokens)))
    (is (equalp (vector (list :provider "p" :model "m")) (getf usage :routes)))))

(test turn-usage-refuses-an-incomplete-or-contradictory-turn
  (is (null (derive-turn-token-usage (coerce (turn-events :end nil) 'vector))))
  ;; A `total-tokens' below input plus output is contradictory.
  (is (null (derive-turn-token-usage
             (coerce (turn-events :usage (list :input-tokens 10 :output-tokens 5
                                               :total-tokens 12
                                               :cache-read-tokens 1 :cache-write-tokens 1))
                     'vector)))))

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(test the-service-measures-a-live-session
  "A mounted meter prices the session's surface and registers its three units."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (mount-token-meter ctx)
    (let ((meter (meter-of ctx))
          (session (session-store-create (store-of ctx) ctx "meter")))
      (session-append session :user/message
                      (create-user-message (vector (text-block "abcd")) (list :kind :user))
                      :surface-op :append)
      (let ((measurement (token-meter-runtime-measure meter session)))
        (is (= 1 (length (token-measurement-nodes measurement))))
        (is (= (estimate-message (create-user-message (vector (text-block "abcd"))
                                                      (list :kind :user)))
               (token-measurement-total-tokens measurement)))
        (is (eq :estimated (getf (getf measurement :baseline) :kind)))
        (is (= (estimate-message (create-user-message (vector (text-block "abcd"))
                                                      (list :kind :user)))
               (token-meter-runtime-estimate-message
                meter (create-user-message (vector (text-block "abcd")) (list :kind :user)))))
        ;; The measurement is stable across a second call with the same tail.
        (is (= (token-measurement-total-tokens measurement)
               (token-measurement-total-tokens
                (token-meter-runtime-measure meter session))))))))

(test an-injected-llm-runtime-is-what-route-pricing-reads
  "The meter prices through the llm runtime instance the composition handed it.

Registering a route adapter on that instance is what makes the image heuristic be
replaced; releasing the adapter puts the fixed heuristic back, which proves the
read is per measurement and goes to the injected instance rather than a lookup."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (multiple-value-bind (llm llm-fiber) (eikonal.harness.test-support.llm-testkit:mount-native-llm ctx)
      (declare (ignore llm-fiber))
      (let ((dispose (llm-register-adapter llm (list "mock")
                                           (make-instance 'priced-image-adapter))))
        (mount-token-meter ctx :llm llm)
        (let* ((meter (meter-of ctx))
               (image (list :type :image :attachment (list :attachment-id "sha256:x")))
               (session (session-store-create (store-of ctx) ctx "route")))
          (session-append session :user/message
                          (create-user-message (vector image) (list :kind :user))
                          :surface-op :append)
          (let ((header (canonical-header
                         (list :config (list :provider "mock" :model "m")))))
            ;; 100 visual + the replacement text's block price, plus role framing:
            ;; the image's structural heuristic is subtracted and replaced.
            (is (= (+ 100 +block-overhead+ (estimate-text-tokens "handle") +role-overhead+)
                   (token-measurement-total-tokens
                    (token-meter-runtime-measure meter session header))))
            (funcall dispose)
            (is (= (+ (estimate-structural-block image) +role-overhead+)
                   (token-measurement-total-tokens
                    (token-meter-runtime-measure meter session header))))))))))

(defun usage-chunk (time usage)
  "One streamed chunk carrying provider USAGE."
  (list :type :chunk :time time :chunk (list :type :usage :usage usage)))

(test a-measurement-detaches-the-usage-it-reports
  "The header promises the measurement shares nothing with live log state, so the
baseline's usage is the meter's own copy: rewriting the log's plist cannot move
what was reported nor what the next call measures.  It also exercises the stream
chunk and request-header branches, which is where an anchored usage comes from."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (mount-token-meter ctx)
    (let ((meter (meter-of ctx))
          (session (session-store-create (store-of ctx) ctx "detach")))
      (let ((usage (list :input-tokens 20 :output-tokens 7)))
      (session-append session :step/start (list :turn 1 :step 1))
      (session-append session :request/header
                      (list :header (eikonal.harness.native.session:canonical-header
                                     (list :config (list :provider "mock" :model "m")))
                            :reason :initial))
      (session-append session :assistant/message
                      (list :stream (vector (usage-chunk 0 usage))
                            :turn 1 :step 1 :usage usage
                            :message (create-assistant-message (vector (text-block "answer"))
                                                               "mock" "m"))
                      :surface-op :append)
      (session-append session :step/end (list :turn 1 :step 1))
      (let* ((measurement (token-meter-runtime-measure meter session))
             (baseline (getf measurement :baseline))
             (reported (getf baseline :usage)))
        (is (eq :usage (getf baseline :kind)))
        (is (equal (list :input-tokens 20 :output-tokens 7) reported))
        (setf (getf reported :input-tokens) 999)
        ;; The folded state, not the object handed out, is what the next call reads:
        ;; with the alias in place the next call would report 999 + 7 instead.
        (is (= (token-measurement-total-tokens measurement)
               (token-measurement-total-tokens
                (token-meter-runtime-measure meter session)))))))))

(test a-meter-without-an-llm-runtime-prices-the-heuristic
  "The llm runtime is an optional constructor argument, not a context lookup.

A composition that mounts no adapter still measures: the calibrated estimator answers,
and the service's own slot is what says no runtime travels with it."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (mount-token-meter ctx)
    (let ((meter (meter-of ctx))
          (session (session-store-create (store-of ctx) ctx "route")))
      (session-append session :user/message
                      (create-user-message (vector (text-block "abcd")) (list :kind :user))
                      :surface-op :append)
      ;; An unregistered route degrades to the heuristic rather than signalling.
      (is (= (estimate-message (create-user-message (vector (text-block "abcd"))
                                                    (list :kind :user)))
             (token-measurement-total-tokens
              (token-meter-runtime-measure
               meter session
               (canonical-header
                (list :config (list :provider "mock" :model "m")))))))
      (is (null (token-meter-service-llm meter))))))

(test re-marking-an-offloaded-image-replaces-its-member
  "The original spreads the object (`{...image, offloaded: true}'), which REPLACES
the member when the block already carries one.  Appending would leave two
`offloaded' pairs, and the structural price strips only the first — so a second
fold over the same image would keep pricing a member the route no longer sends.

The fold step is driven directly: `image/offload' is a projected event word, and
appending one would need the offload plugin's projection definition mounted."
  (let* ((image (list :type :image
                      :attachment (list :attachment-id "sha256:00"
                                        :media-type "image/png"
                                        :bytes 16)
                      :offloaded nil))
         (node (make-meter-surface-node :seq 0 :images (vector image)))
         (marked (eikonal.harness.native.token-meter::%apply-image-offload
                  (vector node)
                  (list :targets (vector (list :seq 0 :image-indexes (vector 0))))))
         (out (aref (meter-surface-node-images (aref marked 0)) 0))
         (marks (loop for (key value) on out by #'cddr
                      when (eq key :offloaded) collect value)))
    ;; Exactly one member, and it is the mark: with the append in place the
    ;; original NIL would still be the first pair any GETF reads.
    (is (equal (list t) marks))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(eikonal.harness.util.test-support:define-test-runner
    run-tests token-meter-suite "Harness token-meter Common Lisp port")
