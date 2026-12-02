;;;; suite.lisp --- the suite, its fixtures, and its entry point
;;;;
;;;; Port of `command-feedback/tests/command-feedback.spec.ts'.  One fixture
;;;; mounts the composition every case drives — the native command registry, the
;;;; live session store, and the two native services the row composes (`/feedback'
;;;; and its `sessionFeedback' Host Remote) — and builds one live agent over a
;;;; store-owned session, which is what the original's `harness' assembles.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The Typert Remote face is not expressible
;;;;     The original's `publishes the exact Gateway namespace and Remote method
;;;;     name' reads `ctx.sessionFeedback.typertRemote' and `remoteMethods(...)'.
;;;;     This repository does not port typert's protocol, so the port has no
;;;;     binding, no namespace, and no method table; the service case checks
;;;;     instead that the Host Remote instance is mounted and is withdrawn with
;;;;     the fiber, and the two recording cases drive SESSION-FEEDBACK-RECORD
;;;;     directly, which is the plain entry point the `record' operation becomes.
;;;;
;;;;   The services are mounted through the native bridge, with `:provide nil'
;;;;     The fixture constructs SESSION-FEEDBACK-SERVICE and
;;;;     COMMAND-FEEDBACK-SERVICE and mounts both through NATIVE-CONTEXT-PLUGIN,
;;;;     resolving the store and the command registry with HOST-SERVICE.  The
;;;;     mount publishes nothing back to the tree, so the fixture holds the
;;;;     instances it constructed; disposing the fiber runs both DEACTIVATE
;;;;     methods, which is the original plugin fiber's scope.
;;;;
;;;;   The anonymous identity is pinned through `$DSH_HOME', not a module mock
;;;;     `vi.mock('@deepseek-ai/dsh-anonymous-user-id', ...)' replaces the module.
;;;;     RUN-TESTS below instead points `$DSH_HOME' at a fresh temporary home for
;;;;     the whole run, so the acknowledgement reports an id this run minted and
;;;;     the user's own home is never touched.  The two cases whose observable
;;;;     claim is that no id was needed — a rejected submission and a Remote
;;;;     recording — assert that no `feedback/record' event was written, which is
;;;;     the half a Common Lisp process can see without a spy.
;;;;
;;;;   A promise is its value, so there is nothing to await
;;;;     Every `await' and the `Promise.all' of the concurrent case are simply
;;;;     sequential calls: the handler is synchronous and finishes before it
;;;;     returns, so dispatch order is call order.
;;;;
;;;;   `snapshotEvents' is SESSION-EVENTS, and Loader exports are not checked
;;;;     A case reads the log through SESSION-EVENTS.  The original's
;;;;     `loader.unwrapExports' and `default' export checks belong to
;;;;     `cordis-loader', which this checkout tests at its own level; the module
;;;;     here publishes one package and no default.

(in-package #:eikonal.harness.native.command-feedback/tests)

(def-suite command-feedback-suite
  :description "Session feedback: command registration and disposal, the Host Remote's recording rules, the command-independent producer, and the human command's lifecycle and normalization.")

(in-suite command-feedback-suite)

;;; ---------------------------------------------------------------------------
;;; Small readers
;;; ---------------------------------------------------------------------------

(defun count-occurrences (fragment text)
  "How many non-overlapping times FRAGMENT appears in TEXT."
  (loop with start = 0
        for position = (search fragment text :start2 start)
        while position
        do (setf start (+ position (length fragment)))
        count 1))

(defun field-stated-p (object name)
  "Whether OBJECT states NAME, whether or not its value is NIL.

A helper rather than a bare `nth-value' form inside `is', because FiveAM treats a
top-level `nth-value' as one of its own predicates and reaches the wrong verdict."
  (nth-value 1 (json-object-field object name)))

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun plug (ctx plugin)
  "Load PLUGIN under CTX, re-signalling a failed load, and answer its fiber."
  (let ((fiber (context-plugin ctx plugin)))
    (when (eq :failed (fiber-state fiber))
      (fiber-await fiber))
    fiber))

(defun runtime-of (ctx)
  "The command registry mounted on CTX."
  (host-service ctx +commands-service-name+))

(defvar *session-counter* 0
  "Makes every session id this run mints distinct.")

(defun mount-command-feedback (ctx)
  "Construct and mount the two native services over CTX.

Answers `(VALUES FIBER FEEDBACK COMMAND)'.  The session store and the command
registry are the instances HOST-SERVICE resolves; the mount publishes nothing back
to the tree (`:provide nil'), so the fixture holds the instances it constructed.
Disposing FIBER stops the native context, which runs both services' DEACTIVATE."
  (let* ((store (host-service ctx +sessions-service-name+))
         (runtime (host-service ctx +commands-service-name+))
         (feedback (make-session-feedback-service :store store))
         (command (make-command-feedback-service :context ctx :runtime runtime)))
    (let ((fiber (context-plugin
                  ctx 'eikonal.harness.native.compat:native-context-plugin
                  (list :services (list feedback command) :provide nil))))
      (when (eq :failed (fiber-state fiber))
        (fiber-await fiber))
      (values fiber feedback command))))

(defun harness ()
  "Mount the native command registry, the live session store, and the two services.

Answers a plist holding the context, the store, the live session, the agent over
it, the mount fiber, and the two constructed service instances.  The session is
store-owned, because the Host Remote resolves a live session through the store and
a detached one would answer `session-not-found'."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.commands-testkit:mount-native-commands ctx)
    (eikonal.harness.test-support.session-testkit:mount-native-session ctx)
    (multiple-value-bind (plugin feedback command) (mount-command-feedback ctx)
      (let* ((store (host-service ctx +sessions-service-name+))
             (session (session-store-create store ctx
                                            (format nil "command-feedback-~d"
                                                    (incf *session-counter*))))
             (agent (make-instance 'agent :id (session-id session) :session session
                                          :inbox nil :ctx ctx)))
        (list :ctx ctx :store store :session session :agent agent
              :plugin plugin :feedback feedback :command command)))))

;;; ---------------------------------------------------------------------------
;;; Execution and the log
;;; ---------------------------------------------------------------------------

(defun execute (test &optional (suffix "") (signal (make-abort-signal)))
  "Execute `/feedback' with SUFFIX through the registry boundary.

Answers NIL or the `(:COMMAND-ID … :RESULT …)' execution.  The signal defaults to
a fresh, open one, which is what a UI adapter dispatches with."
  (command-runtime-execute (runtime-of (getf test :ctx))
                           (getf test :agent)
                           (format nil "/feedback~a" suffix)
                           (vector)
                           signal))

(defun result-of (test &optional (suffix ""))
  "The `:RESULT' of a `/feedback' execution, asserting one happened."
  (let ((execution (execute test suffix)))
    (is (not (null execution)))
    (getf execution :result)))

(defun event-types (session)
  "The type of every event in SESSION's log, oldest first, as a list."
  (loop for event across (session-events session 0 nil :decode nil) collect (event-type event)))

(defun feedback-records (session)
  "The payload of every `feedback/record' event in SESSION's log, oldest first."
  (loop for event across (session-events session 0 nil :decode nil)
        when (eq (event-type event) :feedback/record)
          collect (event-data event)))

(defun feedback-texts (session)
  "The `:TEXT' of each feedback payload, or NIL for the empty-object one."
  (mapcar (lambda (record) (and (consp record) (getf record :text)))
          (feedback-records session)))

(defun command-data (session type)
  "Every payload of a `command/…' event of TYPE in SESSION's log, oldest first."
  (loop for event across (session-events session 0 nil :decode nil)
        when (eq (event-type event) type) collect (event-data event)))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test registers-one-global-command-with-safe-exports-and-disposes-it
  (let* ((test (harness))
         (runtime (runtime-of (getf test :ctx)))
         (agent (getf test :agent)))
    ;; The original asserts its exported plugin `name' equals `command-feedback'.
    ;; A native service is named by its key, so the same metadata check reads the
    ;; instance the row composed.
    (is (eq :command-feedback-service (service-name (getf test :command))))
    (is (equal (list +commands-service-name+) +command-feedback-inject+))
    (let ((descriptor (find "feedback" (command-runtime-list runtime agent)
                            :key (lambda (one) (json-object-field one "name"))
                            :test #'equal)))
      (is (not (null descriptor)))
      (is (equal "@deepseek-ai/dsh-command-feedback"
                 (json-object-field descriptor "definitionId")))
      (is (equal "Record feedback about this session"
                 (json-object-field descriptor "description")))
      (is (equal (list "hint" "<text>")
                 (json-object-field descriptor "input"))))
    (let ((definition (command-runtime-find runtime agent "feedback")))
      (is (not (null definition)))
      ;; `recordInput: false' is a stated member whose value is false.
      (is (field-stated-p definition "recordInput"))
      (is (null (json-object-field definition "recordInput"))))
    (fiber-dispose (getf test :plugin))
    (is (null (command-runtime-find runtime agent "feedback")))))

;;; ---------------------------------------------------------------------------
;;; The Host Remote
;;; ---------------------------------------------------------------------------

(test mounts-the-host-remote-and-withdraws-it-with-the-fiber
  (let* ((test (harness))
         (service (getf test :feedback)))
    (is (not (null service)))
    (is (typep service 'session-feedback-service))
    (fiber-dispose (getf test :plugin))
    (is (not (service-active-p service)))))

(test records-a-remark-on-the-live-session-without-command-bookkeeping
  (let* ((test (harness))
         (session (getf test :session))
         (service (getf test :feedback)))
    (is (equal (list :ok t :value (list :recorded t))
               (session-feedback-record
                service (list :session-id (session-id session)
                              :text "  the diff view is unreadable "
                              :category :product-interaction))))
    (is (equal (list :ok t :value (list :recorded t))
               (session-feedback-record service (list :session-id (session-id session)))))
    (is (equal '(:feedback/record :feedback/record) (event-types session)))
    (is (equal (list (list :text "the diff view is unreadable"
                           :category :product-interaction)
                     +empty-object+)
               (feedback-records session)))))

(test reports-session-not-found-for-a-session-no-live-owner-carries
  (let* ((test (harness))
         (session (getf test :session))
         (service (getf test :feedback)))
    (is (equal (list :ok nil
                     :error (list :code :session-not-found :session-id "no-such-session"))
               (session-feedback-record
                service (list :session-id "no-such-session" :text "lost"))))
    (is (equalp (vector) (session-events session 0 nil :decode nil)))))

;;; ---------------------------------------------------------------------------
;;; The command-independent producer
;;; ---------------------------------------------------------------------------

(test exports-a-command-independent-feedback-producer
  (let* ((test (harness))
         (session (getf test :session)))
    (record-feedback session (list :text "  recorded outside a command  "))
    ;; The second remark is ` <newline><tab> ' — only whitespace.
    (record-feedback session (list :text (format nil " ~%~C " #\Tab)
                                   :category :service-stability))
    (record-feedback session '())
    (is (equal '(:feedback/record :feedback/record :feedback/record)
               (event-types session)))
    ;; Blank text is recorded as absent; an entry with neither member records.
    (is (equal (list (list :text "recorded outside a command")
                     (list :category :service-stability)
                     +empty-object+)
               (feedback-records session)))))

(test publishes-the-fixed-category-taxonomy-in-presentation-order
  (is (equal '(:task-result :instruction-following :product-interaction
               :service-stability :resource-cost :security-privacy-permission
               :other)
             +feedback-categories+)))

;;; ---------------------------------------------------------------------------
;;; The human command
;;; ---------------------------------------------------------------------------

(test acknowledges-feedback-and-records-its-payload-exactly-once
  (let* ((test (harness))
         (session (getf test :session)))
    (is (equal (list :kind :success
                     :text (format nil "Feedback recorded for session ~a~%Anonymous user: ~a."
                                   (session-id session)
                                   (get-or-create-anonymous-user-id)))
               (result-of test " the diff view is unreadable")))
    (is (equal (list "the diff view is unreadable") (feedback-texts session)))
    (let ((run (first (command-data session :command/run))))
      (is (not (null run)))
      ;; The command declares `recordInput' false, so its args are omitted.
      (is (not (field-stated-p run "args"))))
    (is (= 1 (count-occurrences "the diff view is unreadable"
                                (json-stringify (session-events session 0 nil :decode nil)))))))

(test keeps-command-bookkeeping-around-the-authoritative-feedback-event
  (let* ((test (harness))
         (session (getf test :session)))
    (result-of test " nothing else happens")
    (is (equal '(:command/run :feedback/record :command/done)
               (event-types session)))))

(test normalizes-surrounding-whitespace-without-parsing-command-like-content
  (let* ((test (harness))
         (session (getf test :session)))
    ;; The submitted text is ` /plan felt SLOW<newline><tab>twice today '.
    (result-of test (format nil " /plan felt SLOW~%~Ctwice today " #\Tab))
    (is (equal (list (format nil "/plan felt SLOW~%~Ctwice today" #\Tab))
               (feedback-texts session)))))

(test records-each-entry-separately-without-replacing-earlier-ones
  (let* ((test (harness))
         (session (getf test :session)))
    (result-of test " first")
    (result-of test " second")
    (is (equal (list "first" "second") (feedback-texts session)))))

(test records-concurrent-submissions-in-dispatch-order
  (let* ((test (harness))
         (session (getf test :session))
         (signal (make-abort-signal)))
    ;; Command adapters may dispatch consecutive requests without awaiting one
    ;; another; a synchronous handler settles each before the next is dispatched.
    (let ((first (execute test " first" signal))
          (second (execute test " second" signal)))
      (is (equal (list :kind :success
                       :text (format nil "Feedback recorded for session ~a~%Anonymous user: ~a."
                                     (session-id session)
                                     (get-or-create-anonymous-user-id)))
                 (getf first :result)))
      (is (equal (getf first :result) (getf second :result))))
    (is (equal (list "first" "second") (feedback-texts session)))))

(test keeps-every-recorded-event-out-of-model-context-and-derived-history
  (let* ((test (harness))
         (session (getf test :session)))
    (result-of test " invisible to the model")
    (loop for event across (session-events session 0 nil :decode nil)
          do (progn
               ;; A log-only event declares no surface operation.
               (is (not (nth-value 1 (json-object-field event "surfaceOp"))))
               (is (null (derive-event-message event)))))
    (is (equalp (vector) (surface-manager-nodes (session-surface session))))
    (is (equalp (vector) (session-derive-messages session)))))

(test rejects-empty-and-whitespace-only-input-as-a-failed-command-record
  (let* ((test (harness))
         (session (getf test :session))
         (expected (list :kind :error
                         :text (format nil "Feedback text is required. ~a"
                                       +feedback-usage+))))
    (is (equal expected (result-of test)))
    ;; The submitted text is `   <newline><tab> '.
    (is (equal expected (result-of test (format nil "   ~%~C " #\Tab))))
    ;; A rejected submission reaches no producer, so no id is needed and no
    ;; feedback event is written.
    (is (equal '() (feedback-texts session)))
    (is (equal '(:error :error)
               (mapcar (lambda (data) (getf data :kind))
                       (command-data session :command/done))))
    (is (every (lambda (data) (not (nth-value 1 (json-object-field data "args"))))
               (command-data session :command/run)))))

(test records-nothing-when-dispatch-rejects-an-already-cancelled-request
  (let* ((test (harness))
         (session (getf test :session))
         (controller (make-abort-signal))
         (reason (make-condition 'simple-error
                                 :format-control "user cancelled the command")))
    (abort-signal-abort controller reason)
    (let ((signalled (handler-case (progn (execute test " too late" controller) nil)
                       (error (condition) condition))))
      (is (eq reason signalled)))
    (is (equalp (vector) (session-events session 0 nil :decode nil)))))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(defun run-tests ()
  "Run the whole suite under a fresh temporary harness home and report.

`$DSH_HOME' is pointed at a directory this run owns, so the anonymous id the
acknowledgement reports is one this run minted; the previous environment is
restored and the directory removed afterwards.  An error is signalled when
anything failed, so `asdf:test-system' and a non-interactive SBCL run both report
the failure through their exit status."
  (let* ((home (uiop:ensure-directory-pathname
                (format nil "~acommand-feedback-tests-~a/"
                        (uiop:temporary-directory)
                        (random (expt 2 32)))))
         (previous (sb-posix:getenv +eikonal.harness.home-env+)))
    (unwind-protect
         (progn
           (sb-posix:setenv +eikonal.harness.home-env+ (namestring home) 1)
           (let* ((results (run 'command-feedback-suite))
                  (passed (results-status results)))
             (explain! results)
             (format t "~&~:[FAILED~;PASSED~]: Harness session-feedback Common Lisp port~%"
                     passed)
             (unless passed
               (error "The harness session-feedback test suite failed."))
             passed))
      (if previous
          (sb-posix:setenv +eikonal.harness.home-env+ previous 1)
          (sb-posix:unsetenv +eikonal.harness.home-env+))
      (when (uiop:directory-exists-p home)
        (uiop:delete-directory-tree home :validate t)))))
