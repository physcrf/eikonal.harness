;;;; system-prompt-admission.lisp --- prompt admission is decided once per step
;;;;
;;;; One test per upstream `it' in `system-prompt-admission.spec.ts'.  The claim is
;;;; that a step's system prompt is admitted when the step is prepared and then
;;;; held: a retry reuses it, a series start normalizes the surviving versions
;;;; instead of appending a fourth, and a route that cannot carry cached history
;;;; folds every active version into node 0.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   No `waitForIdle'
;;;;     `followup' drives its turn to the end before it answers, so a case reads
;;;;     the log and the served requests as soon as the send returns.
;;;;
;;;;   `toPiContext' is not ported
;;;;     The original reads two facts through the `dsh-llm-pi-ai' projection: the
;;;;     prompt reaches the model as the leading system message, and no user-role
;;;;     message carries it.  That package has no counterpart here, so EXPECT-PLAIN
;;;;     reads the same two facts off the request's own derived messages.
;;;;
;;;;   `vi.spyOn(adapter, 'resolveModel')' is a counting subclass
;;;;     One case counts the exact-model resolutions and one runs a hook as a
;;;;     resolution begins.  Both are members of PROBE-MOCK-ADAPTER here.
;;;;
;;;;   The cancellation case observes and cancels at the same instant
;;;;     The original holds a `Promise.withResolvers' open inside `agent/request'
;;;;     or inside `resolveModel', observes the log, and only then cancels and
;;;;     releases.  Nothing can be held open in a synchronous port, so the
;;;;     observation and the cancellation both happen at that instant, which is
;;;;     the same log state the original reads.
;;;;
;;;;   `it.each' is a `dolist'
;;;;     The iterations one `it.each' covers are iterations of one test here,
;;;;     which is how the other suites fold it.
;;;;
;;;;   `agents.create' is AGENT-REGISTRY-CREATE
;;;;     The original resumes and forks through the loop's own factory, which this
;;;;     port has, but the case reaches the registry directly for the seeded
;;;;     handle; see ADMISSION-RESUMED.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun ok-replies (count)
  "COUNT scripted replies each streaming `ok', the original's `ok' array."
  (loop repeat count collect (text-response "ok")))

(defclass probe-mock-adapter (route-mock-adapter)
  ((resolutions :initform 0 :accessor probe-adapter-resolutions)
   (on-resolve :initarg :on-resolve :initform nil :accessor probe-adapter-on-resolve))
  (:documentation
   "An adapter counting its own route resolutions, and optionally acting as one begins.

The original reaches both facts with a spy on `resolveModel': the count is the
call count, and the hook is the `mockImplementation' one case installs to run
inside the resolution.  A synchronous port has no interval in which to run it
otherwise, so the hook runs once, first, inside this adapter's own method."))

(defmethod adapter-resolve-model ((adapter probe-mock-adapter) provider model
                                  &optional signal)
  (incf (probe-adapter-resolutions adapter))
  (let ((hook (probe-adapter-on-resolve adapter)))
    (when hook
      (setf (probe-adapter-on-resolve adapter) nil)
      (funcall hook)))
  (call-next-method adapter provider model signal))

(defun probe-adapter (script &key on-resolve)
  "One counting scripted adapter, optionally acting ON-RESOLVE once."
  (make-instance 'probe-mock-adapter :script script :on-resolve on-resolve))

(defun admission-resumed (ctx id provider seed)
  "One agent over a session seeded with SEED, the original's `agents.create'.

The seed is a snapshot of the source session's events, so the new instance
restores the surface — and the prompt versions — from the log."
  (getf (agent-registry-create (agent-registry-of ctx) ctx
                               (list :session-id id
                                     :seed seed
                                     :agent-options (list :provider provider
                                                          :model "model")))
        :agent))

(defun admission-harness (&optional adapter)
  "The original's `harness': a capable and a plain route over one admission agent.

Answers a plist holding `:CTX', `:AGENT', `:CAPABLE', `:PLAIN', `:SELECTION', and
`:PROMPT', the mutable cell the assemble listener reads."
  (let* ((ctx (plugin-ctx))
         (capable (or adapter (probe-adapter (ok-replies 8))))
         (plain (probe-adapter (ok-replies 8)))
         (prompt (list "prompt one"))
         (selection (make-model-selection-ref
                     :current (make-model-selection :provider "capable" :model "model"))))
    (setf (route-adapter-system-prompt-update capable) :in-history)
    (llm-register-adapter ctx (list "capable") capable)
    (llm-register-adapter ctx (list "plain") plain)
    (context-on ctx :system-prompt/assemble
                (lambda (assembly context next)
                  (declare (ignore assembly context))
                  (plist-merge (funcall next)
                               :sections (vector (list :name "test"
                                                       :text (car prompt)
                                                       :order 0)))))
    (let ((agent (agent-loop-create (loop-service ctx) "admission"
                                    (list :provider "capable" :model "model"))))
      (install-model-selection (agent-ctx agent) selection)
      (context-on ctx :llm/stream
                  (lambda (request next)
                    ;; Rebuild from copied source events, not the live projection's
                    ;; cached state.
                    (let* ((subject (agent-registry-get (agent-registry-of ctx)
                                                        (getf request :session-id)))
                           (replay (session-create
                                    (session-id (agent-session subject))
                                    :seed (session-events (agent-session subject) 0 nil :decode nil))))
                      (is (same (getf request :messages)
                                (session-derive-messages replay)))
                      (is (null (getf request :system))))
                    (funcall next)))
      (list :ctx ctx :agent agent :capable capable :plain plain
            :selection selection :prompt prompt))))

(defun set-prompt (harness text)
  "Point HARNESS's assemble listener at TEXT."
  (setf (car (getf harness :prompt)) text))

(defun select-route (harness provider)
  "Select PROVIDER/model for the next step that enters prompt assembly."
  (setf (model-selection-ref-current (getf harness :selection))
        (make-model-selection :provider provider :model "model")))

(defun admission-send (agent text)
  "Submit TEXT as an ordinary follow-up and drive its turn to the end."
  (agent-followup agent (user-text text)))

;;; ---------------------------------------------------------------------------
;;; Reading one request
;;; ---------------------------------------------------------------------------

(defun request-system-texts (request)
  "The content of every system-role message REQUEST carries, in order."
  (loop for message across (getf request :messages)
        when (eq (message-role message) :system)
          collect (message-content message)))

(defun request-user-carries-text-p (request needle)
  "Whether any user-role message REQUEST carries holds NEEDLE in a text block."
  (some (lambda (message)
          (and (eq (message-role message) :user)
               (carries-text-p message needle)))
        (request-messages request)))

(defun expect-plain (request prompt)
  "The two facts the original's `expectPlain' reads through `toPiContext'.

Answers whether REQUEST carries the prompt as exactly one system message, with no
user-role message carrying either older version.  `toPiContext' belongs to the
`dsh-llm-pi-ai' package, which this port does not have; the two facts it was read
for are both visible on the request's own derived messages."
  (is (same (list (vector (list :type :text :text prompt)))
            (request-system-texts request)))
  (is (not (or (request-user-carries-text-p request "prompt one")
               (request-user-carries-text-p request "prompt two")))))

(defun replacement-over-itself-p (event)
  "Whether EVENT is a replacement whose range is exactly the node it shadows."
  (let ((source (event-source-event-seqs event)))
    (and source
         (= 1 (length source))
         (same (make-replace-surface-op (aref source 0) (aref source 0))
               (event-surface-op event)))))

;;; ---------------------------------------------------------------------------
;;; Clearing every active version
;;; ---------------------------------------------------------------------------

(test clears-every-active-prompt-version-across-repeated-requests-and-resume
  ;; Both routes are exercised here; the original iterates 'capable' and 'plain'
  ;; through one `it.each'.
  (dolist (provider '("capable" "plain"))
    (let* ((h (admission-harness))
           (agent (getf h :agent))
           (capable (getf h :capable))
           (plain (getf h :plain))
           (session (agent-session agent)))
      (admission-send agent "first")
      (set-prompt h "prompt two")
      (admission-send agent "second")
      (set-prompt h "prompt three")
      (admission-send agent "third")
      ;; Three active versions accumulated on the capable route.
      (is (= 3 (length (request-system-texts (nth-request capable 2)))))
      (select-route h provider)
      (set-prompt h "")
      (admission-send agent "clear")
      (let* ((adapter (if (equal provider "capable") capable plain))
             ;; The first clear request: nothing is derived from the emptied nodes.
             (cleared (car (last (served-requests adapter)))))
        (is (same '() (request-system-texts cleared)))
        (is (not (request-carries-text-p cleared "prompt ")))
        (let ((clear-events (remove-if-not
                             (lambda (event)
                               (eql 4 (getf (event-data event) :turn)))
                             (system-events session))))
          (is (= 3 (length clear-events)))
          (dolist (event clear-events)
            (is (zerop (length (message-content
                                (getf (event-data event) :message)))))
            (is (replacement-over-itself-p event))))
        (let ((count (length (system-events session))))
          ;; An unchanged empty prompt commits nothing at all.
          (admission-send agent "still clear")
          (is (= count (length (system-events session))))
          (is (same '() (request-system-texts (car (last (served-requests adapter))))))
          (let ((resumed (admission-resumed (getf h :ctx) "cleared-resume" provider
                                            (session-events session 0 nil :decode nil))))
            (admission-send resumed "resume clear")
            (is (= count (length (system-events (agent-session resumed)))))
            (is (same '() (request-system-texts (car (last (served-requests adapter))))))
            (set-prompt h "restored instruction")
            (admission-send resumed "restore")
            (is (same (list (vector (list :type :text :text "restored instruction")))
                      (request-system-texts (car (last (served-requests adapter))))))
            (is (not (request-carries-text-p (car (last (served-requests adapter)))
                                            "prompt ")))))))))

;;; ---------------------------------------------------------------------------
;;; Series starts and the routes that carry history
;;; ---------------------------------------------------------------------------

(test normalizes-surviving-prompt-versions-with-unchanged-text-at-a-series-start
  (dolist (reason '("explicit" "tools"))
    (let* ((h (admission-harness))
           (agent (getf h :agent)))
      (admission-send agent "first")
      (set-prompt h "prompt two")
      (admission-send agent "second")
      (if (equal reason "explicit")
          (context-on (getf h :ctx) :agent/pre-step
                      (lambda (payload next)
                        (declare (ignore payload))
                        (let ((decision (funcall next)))
                          (if (eq (getf decision :kind) :enter)
                              (plist-merge decision :starts-request-series t)
                              decision))))
          (tool-runtime-register
           (tools-of (getf h :ctx)) (getf h :ctx)
           (define-content-tool-fixture
             (list :name "extra"
                   :description "extra tool"
                   :parameters +empty-object+
                   :execute (lambda (args exec)
                              (declare (ignore args exec))
                              (vector (list :type :text :text "done")))))))
      (admission-send agent "third")
      ;; The unchanged text folds into node 0 rather than appending a third version.
      (expect-plain (nth-request (getf h :capable) 2) "prompt two")
      (let ((header (car (last (header-events (agent-session agent))))))
        (is (equal (if (equal reason "explicit") :series :change)
                   (getf (event-data header) :reason)))
        (when (equal reason "tools")
          (is (eq t (getf (event-data header) :starts-series))))))))

(test reconciles-compaction-retries-without-replaying-admission
  ;; The older tail survives on the second iteration; the original iterates the
  ;; boolean through one `it.each'.
  (dolist (retain-older '(nil t))
    (let* ((adapter (probe-adapter
                     (list (text-response "one") (text-response "two")
                           (failed-response "context window exceeded" "CONTEXT_LENGTH")
                           (failed-response "context window exceeded" "CONTEXT_LENGTH")
                           (text-response "done"))))
           (h (admission-harness adapter))
           (agent (getf h :agent))
           (ctx (getf h :ctx))
           (session (agent-session agent))
           (assemblies (list 0))
           (pre-steps (list 0))
           (attempts (list 0)))
      (admission-send agent "first")
      (set-prompt h "prompt two")
      (admission-send agent "second")
      (set-prompt h "prompt three")
      ;; Counted from here on, so only the retried turn is measured.
      (context-on ctx :system-prompt/assemble
                  (lambda (assembly context next)
                    (declare (ignore assembly context))
                    (incf (car assemblies))
                    (funcall next)))
      (context-on ctx :agent/pre-step
                  (lambda (payload next)
                    (declare (ignore payload))
                    (incf (car pre-steps))
                    (funcall next)))
      (context-on ctx :agent/request-error
                  (lambda (payload next)
                    (declare (ignore next))
                    (is (equal "CONTEXT_LENGTH" (getf (getf payload :failure) :code)))
                    (when (zerop (car attempts))
                      (let* ((nodes (surface-seqs session))
                             (latest (find-if (lambda (seq)
                                                (eq :system/message
                                                    (event-type (session-at session seq :decode nil))))
                                              nodes :from-end t))
                             (start (if retain-older latest (second nodes)))
                             (from (position start nodes :test #'eql))
                             (to (position latest nodes :test #'eql)))
                        (session-append
                         session :user/message
                         (user-text "compacted history" :plugin "test-compaction")
                         :surface-op (make-replace-surface-op start latest)
                         :source-event-seqs (coerce (subseq nodes from (1+ to))
                                                    'vector))))
                    (incf (car attempts))
                    (list :kind :retry)))
      (admission-send agent "third")
      (is (= 5 (length (served-requests adapter))))
      ;; Assembly and pre-step run once for the step; the retries re-resolve only.
      (is (= 1 (car assemblies)))
      (is (= 1 (car pre-steps)))
      (is (= 5 (probe-adapter-resolutions adapter)))
      ;; A retry retains the assembly accepted for this step, not the new sections.
      (expect-plain (nth-request adapter 3) "prompt three")
      (is (same (getf (nth-request adapter 3) :messages)
                (getf (nth-request adapter 4) :messages)))
      (is (same (vector (list :type :text :text "third"))
                (getf (car (last (request-messages (nth-request adapter 3)))) :content)))
      (let ((events (session-events session 0 nil :decode nil)))
        (is (= 3 (count :step/start (map 'list #'event-type events))))
        (is (= 3 (loop for event across events
                       when (and (eq :user/message (event-type event))
                                 (eq :user (getf (getf (event-data event) :source) :kind)))
                         count 1)))
        (is (same '(:initial :series) (header-reasons session)))
        (is (not (eq :append
                     (event-surface-op
                      (car (last (remove-if-not
                                  (lambda (event)
                                    (eql 3 (getf (event-data event) :turn)))
                                  (system-events session))))))))))))

(test normalizes-capable-history-on-a-plain-route
  ;; The prompt is changed on the second iteration; the original iterates the
  ;; boolean through one `it.each'.
  (dolist (changed '(nil t))
    (let* ((h (admission-harness))
           (agent (getf h :agent))
           (plain (getf h :plain))
           (session (agent-session agent)))
      (admission-send agent "first")
      (set-prompt h "prompt two")
      (admission-send agent "second")
      (is (= 2 (length (request-system-texts (nth-request (getf h :capable) 1)))))
      (select-route h "plain")
      (when changed (set-prompt h "prompt three"))
      (admission-send agent "third")
      (expect-plain (nth-request plain 0) (if changed "prompt three" "prompt two"))
      (let ((replacements (remove-if-not
                           (lambda (event)
                             (not (eq :append (event-surface-op event))))
                           (system-events session))))
        ;; Node 0 is rewritten and the surviving later version emptied.
        (is (= 2 (length replacements)))
        (is (zerop (length (message-content
                            (getf (event-data (first replacements)) :message)))))
        (dolist (event replacements)
          (is (replacement-over-itself-p event))))
      ;; The normalized prompt is stable on the next turn.
      (admission-send agent "fourth")
      (is (= 4 (length (system-events session))))
      (expect-plain (nth-request plain 1) (if changed "prompt three" "prompt two")))))

(test appends-on-the-first-capable-request-after-a-plain-route
  (let* ((h (admission-harness))
         (agent (getf h :agent))
         (capable (getf h :capable))
         (session (agent-session agent))
         (notice (vector (list :type :text
                               :text "[model changed: assistant turns above this point were generated by plain/model; the session continues with capable/model]"))))
    (select-route h "plain")
    (admission-send agent "first")
    (select-route h "capable")
    (set-prompt h "prompt two")
    (admission-send agent "second")
    ;; The plain route's version survives beside the capable one.
    (is (same (list (vector (list :type :text :text "prompt one"))
                    (vector (list :type :text :text "prompt two")))
              (request-system-texts (nth-request capable 0))))
    (let ((messages (request-messages (nth-request capable 0))))
      (is (same '(:system :user :assistant :system :user :user)
                (mapcar #'message-role messages)))
      (is (same (list (vector (list :type :text :text "second")) notice)
                (mapcar (lambda (message) (getf message :content))
                        (last messages 2)))))
    (let ((notices (remove-if-not
                    (lambda (event)
                      (let ((source (getf (event-data event) :source)))
                        (eq (message-source-kind source) :model-selection)))
                    (loop for event across (session-events session 0 nil :decode nil)
                          when (eq :user/message (event-type event)) collect event))))
      (is (= 1 (length notices)))
      (let ((data (event-data (first notices))))
        (is (same notice (getf data :content)))
        (is (same (list :kind :model-selection :form :notice
                        :summary "plain/model → capable/model")
                  (getf data :source)))))))

(test resumes-capable-history-with-a-first-pre-step-replacement
  ;; The first user node is replaced on the second iteration; the original
  ;; iterates the boolean through one `it.each'.
  (dolist (replace '(nil t))
    (let* ((h (admission-harness))
           (agent (getf h :agent))
           (ctx (getf h :ctx))
           (capable (getf h :capable)))
      (admission-send agent "first")
      (set-prompt h "prompt two")
      (admission-send agent "second")
      (let ((resumed (admission-resumed ctx "resumed-capable" "capable"
                                        (session-events (agent-session agent) 0 nil :decode nil))))
        (context-on ctx :agent/pre-step
                    (lambda (payload next)
                      (when (and (eq resumed (getf payload :agent)) replace)
                        (let* ((session (agent-session resumed))
                               (seq (find-if (lambda (node)
                                               (eq :user/message
                                                   (event-type (session-at session node :decode nil))))
                                             (surface-seqs session))))
                          (session-append
                           session :user/message
                           (user-text "compacted history" :plugin "test-compaction")
                           :surface-op (make-replace-surface-op seq seq)
                           :source-event-seqs (vector seq))))
                      (funcall next)))
        (admission-send resumed "resume")
        ;; A first pre-step replacement breaks the series, so the restored history
        ;; normalizes; without one both surviving versions travel.
        (is (same (if replace
                      (list (vector (list :type :text :text "prompt two")))
                      (list (vector (list :type :text :text "prompt one"))
                            (vector (list :type :text :text "prompt two"))))
                  (request-system-texts (nth-request capable 2))))
        (is (same '(:initial :resume)
                  (header-reasons (agent-session resumed))))))))

(test normalizes-restored-history-under-the-resumed-instance-route
  (let* ((h (admission-harness))
         (agent (getf h :agent)))
    (admission-send agent "first")
    (set-prompt h "prompt two")
    (admission-send agent "second")
    (let ((resumed (admission-resumed (getf h :ctx) "resumed" "plain"
                                      (session-events (agent-session agent) 0 nil :decode nil))))
      (admission-send resumed "resume")
      (expect-plain (nth-request (getf h :plain) 0) "prompt two")
      (is (equal :resume
                 (getf (event-data (car (last (header-events (agent-session resumed)))))
                       :reason))))))

;;; ---------------------------------------------------------------------------
;;; Cancellation and concurrent edits
;;; ---------------------------------------------------------------------------

(test cancels-during-admission-with-a-balanced-empty-step-before-input-admission
  ;; The original holds a `Promise.withResolvers' open in the request waterfall on
  ;; the first iteration and inside `resolveModel' on the second; both are the same
  ;; instant of the step, which is where this observes and cancels.
  (dolist (stage '("request" "prepare"))
    (let* ((h (admission-harness))
           (agent (getf h :agent))
           (ctx (getf h :ctx))
           (observed nil))
      (labels ((observe ()
                 (let ((types (event-types (agent-session agent))))
                   (is (not (null (member :step/start types))))
                   (is (null (member :system/message types)))
                   (is (null (member :user/message types)))
                   (is (null (member :request/header types)))
                   (setf observed t))
                 (agent-cancel agent (list :kind :user))))
        (if (equal stage "request")
            (context-on ctx :agent/request
                        (lambda (payload next)
                          (declare (ignore payload))
                          (observe)
                          (funcall next)))
            (setf (probe-adapter-on-resolve (getf h :capable))
                  (lambda () (observe)))))
      (admission-send agent "cancelled")
      (is (eq t observed))
      (is (zerop (length (served-requests (getf h :capable)))))
      (let ((types (event-types (agent-session agent))))
        (is (same '(:step/start :step/end)
                  (remove-if-not (lambda (type)
                                   (member type '(:step/start :step/end)))
                                 types)))
        (is (same '() (remove-if-not
                       (lambda (type)
                         (member type '(:system/message :user/message :request/header)))
                       types)))))))

(test keeps-generic-config-changes-and-concurrent-selection-on-the-same-prepared-route
  (let* ((h (admission-harness))
         (agent (getf h :agent))
         (capable (getf h :capable))
         (plain (getf h :plain))
         (session (agent-session agent)))
    (admission-send agent "first")
    (set-prompt h "prompt two")
    (context-on (getf h :ctx) :agent/request
                (lambda (payload next)
                  (declare (ignore payload))
                  (let ((config (funcall next)))
                    (select-route h "plain")
                    (plist-merge config :temperature 0.5 :max-tokens 100))))
    (admission-send agent "second")
    ;; The selection moved after the route was resolved, so this request still
    ;; belongs to the capable adapter.
    (is (zerop (length (served-requests plain))))
    (let ((second (nth-request capable 1)))
      (is (equal "capable" (getf second :provider)))
      (is (= 0.5 (getf second :temperature)))
      (is (equal 100 (getf second :max-tokens))))
    (is (= 2 (length (request-system-texts (nth-request capable 1)))))
    (is (= 2 (count :user/message (event-types session))))))
