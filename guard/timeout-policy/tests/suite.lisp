;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of `packages/guard/timeout-policy/tests/timeout-policy.spec.ts'.  One
;;;; fixture mounts the composition every case drives — the prompt registry, the
;;;; tool registry, and the timeout policy — over a fresh context, and each case
;;;; registers its own tool before calling it.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A cooperative tool blocks instead of awaiting
;;;;     The original drives its deadlines under fake timers and uses a tool that
;;;;     settles only when its `exec.signal' aborts.  There is no cooperative
;;;;     scheduler here: the timer's callback interrupts the thread that armed it,
;;;;     so the same tool is a thunk that polls its signal until the interrupt
;;;;     latches, and the deadline is a real (small) duration rather than an
;;;;     advanced fake clock.
;;;;
;;;;   A caller abort is staged inside the calling thread
;;;;     The original aborts the upstream controller from the test while the tool
;;;;     awaits.  Nothing else can run while a synchronous body is in flight, so
;;;;     the two abort cases are staged by the body itself: one aborts the caller
;;;;     mid-body (deadline still far away, so the registry's own ABORTED stands),
;;;;     the other lets the deadline fire first and aborts the caller afterwards
;;;;     (too late to change the classification).  Both properties are the
;;;;     original's, and neither depends on wall-clock racing.
;;;;
;;;;   There is no loader-unwrap case
;;;;     The original's real-load-path guard checks that a default export cannot
;;;;     collapse the module namespace and drop `inject'.  A DEFPLUGIN registers
;;;;     its metadata on the name symbol, so those facts are read from the plugin
;;;;     spec instead, which is what the name/inject case below does.

(in-package #:eikonal.harness.guard.timeout-policy/tests)

(def-suite timeout-policy-suite
  :description "The cooperative tool-call timeout enforcer: delegation, signal derivation and restoration, TOOL_TIMEOUT replacement, and disposal.")

(in-suite timeout-policy-suite)

;;; ---------------------------------------------------------------------------
;;; Mounting the composition
;;; ---------------------------------------------------------------------------
;;; Cordis records a startup failure on the fiber instead of signalling out of
;;; the load, so a case that means to observe the failure calls FIBER-AWAIT,
;;; which rethrows it.

(defun load-plugin (ctx plugin &optional config)
  "Load PLUGIN under CTX, re-signalling a failed load and answering the fiber."
  (let ((fiber (if config
                   (context-plugin ctx plugin config)
                   (context-plugin ctx plugin))))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun mounted ()
  "A fresh context with the prompt registry, the tool registry, and the policy.

The prompt registry is mounted first because the tool registry injects it, and the
policy last because it injects `tools'."
  (let ((ctx (make-context)))
    (load-plugin ctx 'eikonal.harness.core.system-prompt:system-prompt '())
    (load-plugin ctx 'tool-runtime)
    (load-plugin ctx 'timeout-policy)
    ctx))

(defun registry-of (ctx)
  "The tool registry CTX provides, read by the name a consumer would use."
  (context-get ctx +tool-runtime-service-name+))

(defun register (ctx definition)
  "Register DEFINITION through CTX's registry."
  (tool-runtime-register (registry-of ctx) ctx definition))

(defun call (ctx name &key signal (arguments +empty-object+))
  "Execute NAME through CTX's registry and answer the final result.

An omitted SIGNAL is a fresh un-aborted one."
  (tool-runtime-execute
   (registry-of ctx)
   (list :call-id "c1" :name name :arguments arguments
         :signal (or signal (make-abort-signal)))))

(defun text-of (result)
  "RESULT's first text block's text."
  (getf (first (coerce (getf result :content) 'list)) :text))

(defun error-message-of (result)
  "RESULT's structured failure message, or NIL for a success."
  (getf (getf result :error) :message))

(defun error-info-of (result)
  "RESULT's structured failure identity, or NIL for a success."
  (getf (getf result :error) :info))

;;; ---------------------------------------------------------------------------
;;; Waiting for an abort
;;; ---------------------------------------------------------------------------

(defun wait-for-abort (signal &optional (limit 2.0))
  "Block until SIGNAL aborts, or LIMIT seconds pass, and answer whether it did.

The timer's callback interrupts this thread rather than running on one of its own,
so polling sees the latch as soon as the timer fires; the limit is what keeps a
timer that never fires from hanging the suite."
  (let ((until (+ (get-internal-real-time)
                  (round (* limit internal-time-units-per-second)))))
    (loop while (and (not (abort-signal-aborted-p signal))
                     (<= (get-internal-real-time) until))
          do (sleep 0.005))
    (abort-signal-aborted-p signal)))

;;; ---------------------------------------------------------------------------
;;; Tool fixtures
;;; ---------------------------------------------------------------------------

(defun ok-tool (name &key timeout-ms capture)
  "A tool that answers `ok', optionally recording the signal its body received.

CAPTURE is called with the signal the body was handed, which is what the
delegation and derivation cases read."
  (define-content-tool-fixture
    (list :name name
          :description "answers ok"
          :parameters +empty-object+
          :timeout-ms timeout-ms
          :execute (lambda (args exec)
                     (declare (ignore args))
                     (when capture (funcall capture (getf exec :signal)))
                     (vector (list :type :text :text "ok"))))))

(defun cooperative-tool (name &key (timeout-ms 100))
  "A cooperative tool: it answers only after its body's signal aborts."
  (define-content-tool-fixture
    (list :name name
          :description "stops when aborted"
          :parameters +empty-object+
          :timeout-ms timeout-ms
          :execute (lambda (args exec)
                     (declare (ignore args))
                     (wait-for-abort (getf exec :signal))
                     (vector (list :type :text :text "stopped cooperatively"))))))

(defun abort-throwing-tool (name &key (timeout-ms 100))
  "A cooperative tool that THROWS its own upstream-abort error when aborted, the
web-provider shape the original's second replacement case models."
  (define-content-tool-fixture
    (list :name name
          :description "throws WEB_ABORTED when aborted"
          :parameters +empty-object+
          :timeout-ms timeout-ms
          :execute (lambda (args exec)
                     (declare (ignore args))
                     (wait-for-abort (getf exec :signal))
                     (error (make-condition 'harness-error
                                            :message "web fetch aborted"
                                            :code "WEB_ABORTED"))))))

;;; ---------------------------------------------------------------------------
;;; Delegation: unconfigured and fast tools
;;; ---------------------------------------------------------------------------

(test a-tool-with-no-declared-budget-delegates-unchanged-and-keeps-the-caller-signal
  (let* ((ctx (mounted))
         (seen nil)
         (upstream (make-abort-signal)))
    (register ctx (ok-tool "probe" :capture (lambda (signal) (setf seen signal))))
    (let ((result (call ctx "probe" :signal upstream)))
      (is (not (getf result :is-error)))
      (is (equal "ok" (text-of result)))
      (is (eq upstream seen)))))

(test a-budgeted-tool-that-returns-fast-keeps-its-own-result
  (let ((ctx (mounted)))
    (register ctx (ok-tool "fast" :timeout-ms 10000))
    (let ((result (call ctx "fast")))
      (is (not (getf result :is-error)))
      (is (equal "ok" (text-of result))))))

(test a-budgeted-tool-receives-the-derived-deadline-signal-not-the-caller-signal
  (let* ((ctx (mounted))
         (seen nil)
         (upstream (make-abort-signal)))
    (register ctx (ok-tool "probe" :timeout-ms 10000
                                  :capture (lambda (signal) (setf seen signal))))
    (call ctx "probe" :signal upstream)
    (is (not (null seen)))
    (is (not (eq upstream seen)))))

;;; ---------------------------------------------------------------------------
;;; Signal restoration
;;; ---------------------------------------------------------------------------

(test restores-the-caller-signal-for-post-execute-after-wrapping
  (let* ((ctx (mounted))
         (post nil)
         (upstream (make-abort-signal)))
    (register ctx (ok-tool "fast" :timeout-ms 10000))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore result))
                  (setf post (getf exec :signal))
                  (funcall next)))
    (call ctx "fast" :signal upstream)
    (is (eq upstream post))))

;;; ---------------------------------------------------------------------------
;;; Replacement: the deadline wins
;;; ---------------------------------------------------------------------------

(test replaces-a-cooperative-result-with-tool-timeout-when-the-deadline-fires
  (let ((ctx (mounted)))
    (register ctx (cooperative-tool "slow" :timeout-ms 100))
    (let ((result (call ctx "slow")))
      (is (getf result :is-error))
      (is (equal "Error: tool call timed out after 100ms" (text-of result)))
      (is (equal (list :message "tool call timed out after 100ms"
                       :info (list :name "ToolTimeoutError" :code "TOOL_TIMEOUT"))
                 (getf result :error))))))

(test replaces-a-provider-owned-abort-error-with-tool-timeout-when-the-signal-was-ours
  (let ((ctx (mounted)))
    (register ctx (abort-throwing-tool "aborter" :timeout-ms 100))
    (let ((result (call ctx "aborter")))
      (is (getf result :is-error))
      (is (equal "Error: tool call timed out after 100ms" (text-of result)))
      (is (equal (list :message "tool call timed out after 100ms"
                       :info (list :name "ToolTimeoutError" :code "TOOL_TIMEOUT"))
                 (getf result :error))))))

(test preserves-the-registry-aborted-result-when-the-caller-aborts-first
  ;; The deadline is far away, so the body aborting the caller mid-flight is an
  ;; ordinary upstream cancel and the registry's own ABORTED result must stand.
  (let* ((ctx (mounted))
         (upstream (make-abort-signal)))
    (register ctx
              (define-content-tool-fixture
                (list :name "slow"
                      :description "aborts its caller"
                      :parameters +empty-object+
                      :timeout-ms 60000
                      :execute (lambda (args exec)
                                 (declare (ignore args exec))
                                 (abort-signal-abort upstream 'user-cancelled)
                                 (vector (list :type :text :text "stopped cooperatively"))))))
    (let ((result (call ctx "slow" :signal upstream)))
      (is (getf result :is-error))
      (is (equal "Error: tool call aborted" (text-of result)))
      (is (equal (list :message "tool call aborted"
                       :info (list :name "AbortError" :code +tool-aborted+))
                 (getf result :error))))))

(test keeps-tool-timeout-when-the-deadline-wins-before-a-later-caller-abort
  ;; The first cause stands: the timer's expiry is classified as this plugin's
  ;; TOOL_TIMEOUT even though the caller aborts afterwards.
  (let* ((ctx (mounted))
         (upstream (make-abort-signal)))
    (register ctx
              (define-content-tool-fixture
                (list :name "slow-cleanup"
                      :description "aborts the caller after its cleanup"
                      :parameters +empty-object+
                      :timeout-ms 100
                      :execute (lambda (args exec)
                                 (declare (ignore args))
                                 (wait-for-abort (getf exec :signal))
                                 (abort-signal-abort upstream 'too-late)
                                 (vector (list :type :text :text "cleanup complete"))))))
    (let ((result (call ctx "slow-cleanup" :signal upstream)))
      (is (getf result :is-error))
      (is (equal (list :message "tool call timed out after 100ms"
                       :info (list :name "ToolTimeoutError" :code "TOOL_TIMEOUT"))
                 (getf result :error))))))

;;; ---------------------------------------------------------------------------
;;; The contract and the metadata
;;; ---------------------------------------------------------------------------

(test the-plugin-owns-the-tool-timeout-code
  (is (equal "TOOL_TIMEOUT" +tool-timeout+)))

(test keeps-its-name-inject-list-and-callback-in-the-plugin-spec
  (let ((spec (find-plugin-by-name "timeout-policy")))
    (is (equal "timeout-policy" (plugin-spec-name spec)))
    (is (equal (list +tool-runtime-service-name+) (plugin-spec-inject spec)))
    (is (functionp (plugin-spec-callback spec)))))

;;; ---------------------------------------------------------------------------
;;; Disposal (HMR safety)
;;; ---------------------------------------------------------------------------

(test removes-its-tools-execute-listener-when-the-plugin-fiber-disposes
  (let* ((ctx (make-context))
         (seen nil)
         (upstream (make-abort-signal)))
    (load-plugin ctx 'eikonal.harness.core.system-prompt:system-prompt '())
    (load-plugin ctx 'tool-runtime)
    (register ctx (ok-tool "probe" :timeout-ms 10000
                                  :capture (lambda (signal) (setf seen signal))))
    (let ((fiber (load-plugin ctx 'timeout-policy)))
      (call ctx "probe" :signal upstream)
      (is (not (eq upstream seen)))
      (fiber-dispose fiber)
      (setf seen nil)
      (call ctx "probe" :signal upstream)
      (is (eq upstream seen)))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system' and a non-interactive
SBCL run both report the failure through their exit status."
  (let* ((results (run 'timeout-policy-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness tool-call timeout policy suite Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness tool-call timeout policy test suite failed."))
    passed))
