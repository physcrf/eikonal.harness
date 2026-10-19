;;;; spawn.lisp --- what a spawn-teammate request must satisfy
;;;;
;;;; Port of the admission rules in `TeamRoster.spawn' and `spawnAdmitted'
;;;; (`packages/experimental/agent-team/src/roster.ts'): the member name rule, the
;;;; required texts, the context choice, and the two count rules a Team enforces.
;;;;
;;;; Differences from the original:
;;;;   The rules are functions
;;;;     The original checks them inside the roster's transaction.  Here the name, the
;;;;     request, and the admission are separate so a command can refuse before it opens
;;;;     a transaction — and so a test can see each refusal's code.

(in-package #:eikonal.harness.experimental.agent-team)

(defparameter +max-member-name-length+ 64
  "The longest teammate name.")

(defparameter +max-text-length+ 200
  "The longest description or provider a spawn states.")

(defparameter +member-contexts+ '(:fresh :fork)
  "The two ways a teammate begins: with no history, or from the lead's.")

(defun %spawn-fail (code format-control &rest arguments)
  (error 'team-invalid-argument
         :message-text (apply #'format nil format-control arguments)
         :code code))

(defun member-name (value)
  "VALUE validated as a teammate's model-facing name.

The name is lower-kebab-case, at most 64 characters, and never `lead', which is the
pseudo-member the roster resolves to the root itself."
  (unless (and (stringp value)
               (ppcre:scan +member-name-scanner+ value)
               (<= (length value) +max-member-name-length+)
               (not (equal value "lead")))
    (error 'team-invalid-argument
           :code "TEAM_INVALID_MEMBER_NAME"
           :message-text "teammate name must be lower-kebab-case, at most 64 characters, and not \"lead\""))
  value)

(defun validate-spawn-request (request)
  "REQUEST validated as one spawn command, answering the member fields it states.

The name and the two required texts are checked here; `context' must be one of the two
choices, because a teammate either starts fresh or forks the lead's history."
  (let ((context (getf request :context)))
    (unless (member context +member-contexts+ :test #'eq)
      (%spawn-fail "TEAM_INVALID_ARGUMENT" "context must be fresh or fork"))
    (list :name (member-name (getf request :name))
          :description (required-text (getf request :description) "description"
                                      +max-text-length+)
          :provider (required-text (getf request :provider) "provider" +max-text-length+)
          :context context
          :prompt (getf request :prompt))))

(defun spawn-admission (state request max-members)
  "The refusals a validated REQUEST meets against STATE, or NIL when it may proceed.

A name is used once per Team — the roster never renames a member, so a used name is a
user-visible identity — and the member limit is a deployment ceiling, not a warning."
  (let* ((member (validate-spawn-request request))
         (name (getf member :name)))
    (when (find name (getf state :members)
                :key (lambda (candidate) (getf candidate :name)) :test #'equal)
      (%spawn-fail "TEAM_MEMBER_NAME_TAKEN" "teammate name ~s was already used in this Team" name))
    (when (>= (length (getf state :members)) max-members)
      (%spawn-fail "TEAM_MEMBER_LIMIT" "Team member limit ~a reached" max-members))
    member))

(defun spawn-caller-refusal (role disposed-p)
  "The refusal a spawn call meets from its caller's role, or NIL.

Only the lead creates teammates, and a disposing service accepts no new work: both are
refusals before any transaction, so a failed call leaves nothing behind."
  (cond
    (disposed-p (%spawn-fail "TEAM_DISPOSED" "Agent Teams service is disposing"))
    ((not (eq role :lead))
     (%spawn-fail "TEAM_LEAD_REQUIRED" "only the Team Lead can create teammates"))
    (t nil)))
