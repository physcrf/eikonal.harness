;;;; index.lisp --- the human-facing `/goal' command
;;;;
;;;; Port of `goal/command-goal/src/index.ts'.  One Codex-shaped slash command
;;;; over the persisted same-session goal domain: it parses only the grammar it
;;;; owns (an empty line shows, the four exact control words control, `edit '
;;;; edits, and anything else is an objective), renders the durable view without
;;;; exposing compare-and-set internals, and drives the goal service through the
;;;; command registry boundary the UI adapters share.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The command kinds are keyword tags
;;;;     Upstream's `GoalCommand' is a closed discriminated union of object
;;;;     literals.  Here each member is a plist tagged by `:KIND', and the closed
;;;;     union's backstop (`assertNever') is ASSERT-NEVER from EIKONAL.HARNESS.UTIL.VALUES, so
;;;;     the same unreachable branch is written the way the rest of the port
;;;;     writes it.
;;;;   A missing blocker reason is a defined condition
;;;;     `renderGoal' throws a bare `TypeError' when a blocked goal carries no
;;;;     reason.  GOAL-RENDER-INVARIANT-ERROR carries the same sentence, so the
;;;;     backstop is a class a caller can route on rather than a bare error.
;;;;   `name' and `inject' are constants, and the module's shape is the plugin
;;;;     Upstream exports `name' and `inject' as module members, and the
;;;;     Loader-safety cases assert that the namespace carries no `default' export
;;;;     and that `unwrapExports' returns it unchanged.  A Common Lisp plugin is a
;;;;     plain function whose name and injection list are recorded on its plugin
;;;;     spec, so +COMMAND-GOAL-NAME+ and +COMMAND-GOAL-INJECT+ are those two
;;;;     members and the namespace-shape assertions have no further counterpart.
;;;;   A promise is its value, and the command handler is synchronous
;;;;     `executeGoalCommand' is synchronous: the goal service's members answer a
;;;;     value, not a promise, so no `await' appears.  The handler contract is the
;;;;     synchronous `CommandResult' EIKONAL.HARNESS.INTERACTION.COMMANDS documents.
;;;;   `ctx.goals' is resolved through the context by its service name
;;;;     `ctx.goals.get(...)' reads the injected `goals' service.  This resolves
;;;;     the same service with CONTEXT-GET over the plugin's own context, which is
;;;;     where the injection placed it.
;;;;   A `GoalError' is caught by class
;;;;     `error instanceof GoalError' becomes HANDLER-CASE over GOAL-ERROR; every
;;;;     other failure is re-signalled, which is what the original's rethrow does.

(in-package #:eikonal.harness.native.command-goal)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +command-goal-name+ "command-goal"
  :test #'equalp
  :documentation "The plugin's registered name.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test answers the old value when
the new one is equal, so a reload replaces the equal string without the EQL
mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +command-goal-inject+
    (list +commands-service-name+ +goal-service-name+)
  :test #'equalp
  :documentation "The services the plugin reads: the command registry it registers into and the
goal domain it drives.

A list rather than a vector: the inject resolver reads a list as service names
and refuses anything else.  The order is the original's `['commands', 'goals']'.
A constant: the EQUALP test makes a reload safe here for the same reason it does
for the plugin name — the new equal list replaces the old one without an EQL
mismatch.")

(alexandria:define-constant +goal-usage+ "Usage: /goal [<objective>|clear|edit <objective>|pause|resume]"
  :test #'equalp
  :documentation "The usage line the empty and invalid-edit results append.")

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page #\Vt)
  :test #'equalp
  :documentation "The characters `String.prototype.trim' strips on the ASCII side.")

;;; ---------------------------------------------------------------------------
;;; Reading the goal view
;;; ---------------------------------------------------------------------------

(defun %trim (text)
  "TEXT without leading or trailing whitespace, the original's `.trim()'."
  (string-trim +whitespace+ text))

(defun %name-text (value)
  "VALUE as the lower-case name text a keyword spells."
  (if (stringp value) value (string-downcase (symbol-name value))))

(defun %space-p (character)
  "Whether CHARACTER is one the lookahead `\\s' matches on the ASCII side."
  (member character +whitespace+ :test #'char=))

;;; ---------------------------------------------------------------------------
;;; The grammar
;;; ---------------------------------------------------------------------------

(defun parse-goal-command (raw-input)
  "Parse only the grammar RAW-INPUT's `/goal' owns.

Answers a command plist tagged by `:KIND' — `(:KIND :SHOW)', `(:KIND :CLEAR)',
`(:KIND :PAUSE)', `(:KIND :RESUME)', `(:KIND :INVALID-EDIT)',
`(:KIND :CREATE :OBJECTIVE text)', or `(:KIND :EDIT :OBJECTIVE text)'.  An empty
line shows the status; the four exact control words control; `edit' alone is an
invalid edit; `edit ' followed by whitespace edits; and any other non-empty input
is an objective."
  (let ((input (%trim raw-input)))
    (when (zerop (length input))
      (return-from parse-goal-command (list :kind :show)))
    (let ((control (string-downcase input)))
      (cond ((equal control "clear") (list :kind :clear))
            ((equal control "pause") (list :kind :pause))
            ((equal control "resume") (list :kind :resume))
            ((equal control "edit") (list :kind :invalid-edit))
            ((and (>= (length input) 5)
                  (string-equal "edit" (subseq input 0 4))
                  (%space-p (char input 4)))
             (list :kind :edit :objective (%trim (subseq input 4))))
            (t (list :kind :create :objective input))))))

;;; ---------------------------------------------------------------------------
;;; Rendering
;;; ---------------------------------------------------------------------------

(defun phase-label (phase)
  "Human label for one durable goal PHASE."
  (case phase
    (:active "active")
    (:paused "paused")
    (:blocked "blocked")
    (:complete "complete")
    (t (assert-never phase "goal phase"))))

(defun command-hint (goal)
  "Commands that are meaningful from GOAL's exact live state."
  (let ((phase (getf goal :phase)))
    (if (eq phase :active)
        (if (eq (getf goal :activation) :armed)
            "/goal edit <objective>, /goal pause, /goal clear"
            "/goal edit <objective>, /goal resume, /goal clear")
        (case phase
          ((:paused :blocked) "/goal edit <objective>, /goal resume, /goal clear")
          (:complete "/goal <objective>, /goal clear")
          (t (assert-never phase "goal phase"))))))

(defun render-goal (title goal)
  "Render direct UI output for GOAL without exposing compare-and-set internals.

A blocked goal carries its validated blocker explanation on one `Blocker' line."
  (let* ((phase (getf goal :phase))
         (reason (and (eq phase :blocked) (getf goal :blocked-reason)))
         (blocker '()))
    (when (and (eq phase :blocked) (null reason))
      (error 'goal-render-invariant-error))
    (setf blocker (if reason
                      (list (format nil "Blocker: ~a: ~a"
                                    (getf reason :code) (getf reason :message)))
                      '()))
    (list :kind :success
          :text (format nil "~{~a~^~%~}"
                        (append (list title
                                      (format nil "Status: ~a" (phase-label phase)))
                                blocker
                                (list (format nil "Objective: ~a" (getf goal :objective))
                                      (format nil "Rounds: ~a/~a"
                                              (getf goal :rounds-started)
                                              (getf goal :max-goal-rounds))
                                      (format nil "Activation: ~a"
                                              (%name-text (getf goal :activation)))
                                      ""
                                      (format nil "Commands: ~a" (command-hint goal))))))))

(defun goal-ref (goal)
  "GOAL's exact current compare-and-set ref."
  (list :id (getf goal :id) :revision (getf goal :revision)))

(defun missing-goal (action)
  "Direct error for an operation that requires a current goal."
  (list :kind :error
        :text (format nil "No goal is currently set; /goal ~a requires one. ~a"
                      action +goal-usage+)))

;;; ---------------------------------------------------------------------------
;;; The attachment hand-off
;;; ---------------------------------------------------------------------------

(defun submit-objective-attachments (invocation)
  "Submit INVOCATION's admitted composer attachments as one model-visible message.

The attachments precede a fixed text block naming their role, so a later goal
round reads them from ordinary session history without the goal domain storing
attachment state.  A plain invocation submits nothing."
  (let ((attachments (getf invocation :attachments)))
    (when (plusp (length attachments))
      (agent-followup
       (getf invocation :agent)
       (create-user-message
        (concatenate 'vector
                     attachments
                     (vector (list :type :text
                                   :text "Reference attachments for the goal objective.")))
        (list :kind :user))))))

;;; ---------------------------------------------------------------------------
;;; Execution
;;; ---------------------------------------------------------------------------

(defun %run-goal-command (ctx invocation command)
  "Execute one parsed human COMMAND through the domain that owns persistence."
  (let* ((agent (getf invocation :agent))
         (goals (host:context-get ctx +goal-service-name+))
         (current (goal-service-get goals agent))
         (objective (getf command :objective)))
    (case (getf command :kind)
      (:show
       (if (null current)
           (list :kind :success
                 :text (format nil "No goal is currently set.~%~a" +goal-usage+))
           (render-goal "Goal" current)))
      (:invalid-edit
       (list :kind :error
             :text (format nil "Goal editing requires a replacement objective.~%~a"
                           +goal-usage+)))
      (:create
       (if (and current (not (eq (getf current :phase) :complete)))
           (list :kind :error
                 :text (format nil "A goal is already ~a. Use /goal edit <objective> to change it or /goal clear before replacing it."
                               (phase-label (getf current :phase))))
           (let ((created (goal-service-create goals agent (list :objective objective))))
             (submit-objective-attachments invocation)
             (render-goal "Goal created" created))))
      (:edit
       (cond ((null current) (missing-goal "edit"))
             ((eq (getf current :phase) :complete)
              (let ((replaced (goal-service-create goals agent (list :objective objective))))
                (submit-objective-attachments invocation)
                (render-goal "Goal created" replaced)))
             (t
              (let ((edited (goal-service-edit goals agent (goal-ref current)
                                               (list :objective objective))))
                (submit-objective-attachments invocation)
                (render-goal "Goal updated" edited)))))
      (:pause
       (if (null current)
           (missing-goal "pause")
           (render-goal "Goal paused" (goal-service-pause goals agent (goal-ref current)))))
      (:resume
       (if (null current)
           (missing-goal "resume")
           (render-goal "Goal resumed" (goal-service-resume goals agent (goal-ref current)))))
      (:clear
       (if (null current)
           (list :kind :success :text "No goal to clear.")
           (progn (goal-service-clear goals agent (goal-ref current))
                  (list :kind :success :text "Goal cleared."))))
      (t (assert-never (getf command :kind) "goal command")))))

(defun execute-goal-command (ctx invocation)
  "Execute one parsed human command from INVOCATION through the goal domain.

Attachments accompany only a create or an edit, and a `GoalError' the domain
raises becomes one stable command error; every other failure is re-signalled."
  (let ((command (parse-goal-command (getf invocation :raw-input)))
        (attachments (getf invocation :attachments)))
    (when (and (plusp (length attachments))
               (not (member (getf command :kind) '(:create :edit))))
      (return-from execute-goal-command
        (list :kind :error
              :text "Attachments only accompany a goal objective: /goal <objective> or /goal edit <objective>.")))
    (handler-case
        (%run-goal-command ctx invocation command)
      (goal-error ()
        (list :kind :error
              :text "The goal command is not valid for the current state. Run /goal to view available commands.")))))

;;; ---------------------------------------------------------------------------
;;; The plugin
;;; ---------------------------------------------------------------------------

(defun register-command-goal (ctx runtime)
  "Register the Codex-shaped `/goal' command over RUNTIME, the command registry.

CTX is the context the handler closes over: the executor resolves the goal service
through it when a command runs, so the registration and the execution share one
lookup base."
  (command-runtime-register
   runtime
   ctx
   (list "definitionId" (command-definition-id "@deepseek-ai/dsh-command-goal")
         "name" "goal"
         "description" "Set or view the goal for a long-running task"
         "input" (list "hint" "[<objective>|clear|edit <objective>|pause|resume]"
                       "attachments" t)
         "handler" (lambda (invocation) (execute-goal-command ctx invocation)))))

(define-service command-goal-service
    (:requires
     (list eikonal.harness.native.commands:+commands-service-name+
           eikonal.harness.native.goal:+goal-service-name+)
     :documentation
     "The human-facing `/goal' command as a native service.

CONTEXT is the lookup base the executor closes over; RUNTIME is the command
registry the definition registers into.")
  ((context :initarg :context :reader command-goal-service-context)
   (runtime :initarg :runtime :reader command-goal-service-runtime)
   (disposer :initform nil :accessor command-goal-service-disposer)))

(defmethod activate ((service command-goal-service))
  (setf (command-goal-service-disposer service)
        (register-command-goal (command-goal-service-context service)
                               (command-goal-service-runtime service)))
  service)

(defmethod deactivate ((service command-goal-service))
  (let ((disposer (command-goal-service-disposer service)))
    (when disposer
      (funcall disposer)
      (setf (command-goal-service-disposer service) nil))
    (values)))
