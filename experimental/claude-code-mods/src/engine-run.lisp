;;;; engine-run.lisp --- the engine's load, raise, and invoke orchestration
;;;;
;;;; Port of the `ModsEngine' surface in `packages/experimental/claude-code-mods/
;;;; src/engine.ts': loading a mod into the registry in chain order, raising one
;;;; event through the selected hooks, and turning one `$' call back into the
;;;; event it names.  The pieces it composes are already here: MODULE.LISP loads a
;;;; mod, CHAIN.LISP runs one event, API.LISP builds the `$', and ENGINE.LISP
;;;; serves the host ops.
;;;;
;;;; Differences from the original:
;;;;   The engine is a struct, and its options are plist members
;;;;     `ModsEngine' takes an options record of `ops', `stateKey', `budgetMs',
;;;;     `catchBudgetMs', and `report'; here they are the same keys on a struct a
;;;;     caller constructs directly.  A synchronous port has no `close' promise to
;;;;     await, so the timer sets close inline.
;;;;   `add' runs the mod's `register' inline
;;;;     `registerMod' is synchronous here (see MODULE.LISP), so a mod that throws
;;;;     fails the add, exactly as the original's rejected promise does.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defstruct (mods-engine
            (:constructor make-mods-engine
                (&key report ops state-key now sleep (budget-ms 5000)
                      (catch-budget-ms nil))))
  "One engine: the loaded mods, the per-session state, and the host's seams."
  (registry (make-instance 'hook-registry))
  (state (make-instance 'state-store))
  (timer-sets (make-hash-table :test #'equal))
  (next-order 0)
  (report nil)
  (ops nil :read-only t)
  (state-key (lambda (binding) (declare (ignore binding)) "") :read-only t)
  (now (lambda () 0) :read-only t)
  (sleep nil :read-only t)
  (budget-ms 5000 :read-only t)
  (catch-budget-ms nil :read-only t))

(defun engine-report (engine line)
  "Forward one diagnostic LINE to the engine's report seam."
  (let ((report (mods-engine-report engine)))
    (when report (funcall report line))))

;;; ---------------------------------------------------------------------------
;;; Loading and unloading
;;; ---------------------------------------------------------------------------

(defun engine-add (engine definition)
  "Load DEFINITION and answer its loaded mod.

A name already loaded is refused before the register runs."
  (let ((name (getf definition :name)))
    (when (some (lambda (mod) (equal (loaded-mod-name mod) name))
                (hook-registry-list (mods-engine-registry engine)))
      (error "mod ~s not loaded: another mod of that name is already loaded" name))
    (let ((order (mods-engine-next-order engine)))
      (incf (mods-engine-next-order engine))
      (multiple-value-bind (mod hooks) (register-mod definition order)
        (hook-registry-add (mods-engine-registry engine) mod hooks)
        mod))))

(defun engine-remove (engine name)
  "Remove the mod named NAME, answering whether one was loaded."
  (let ((present (some (lambda (mod) (equal (loaded-mod-name mod) name))
                       (hook-registry-list (mods-engine-registry engine)))))
    (hook-registry-remove (mods-engine-registry engine) name)
    (and present t)))

;;; ---------------------------------------------------------------------------
;;; The `$' for one mod
;;; ---------------------------------------------------------------------------

(defun timers-of (engine mod session-key)
  "MOD's timers under SESSION-KEY, created on first use."
  (let ((key (format nil "~a~c~a" session-key (code-char 0) (loaded-mod-name mod))))
    (or (gethash key (mods-engine-timer-sets engine))
        (setf (gethash key (mods-engine-timer-sets engine))
              (make-timer-set :owner (loaded-mod-name mod)
                              :report (mods-engine-report engine))))))

(defun engine-api (engine mod clock binding signal)
  "Build the `$' for MOD inside one event."
  (make-mods-api
   (make-api-binding
    :mod mod
    :clock clock
    :report (mods-engine-report engine)
    :timers (timers-of engine mod (funcall (mods-engine-state-key engine) binding))
    :invoke (lambda (op input)
              (engine-invoke engine mod op input binding signal)))))

;;; ---------------------------------------------------------------------------
;;; Raising one event
;;; ---------------------------------------------------------------------------

(defun engine-raise (engine event input core &key binding signal raised-by validate-next)
  "Raise EVENT through the selected hooks, with CORE beneath every hook.

Answers the value the outermost hook (or CORE) answered.  A raised-by mod sees
only the mods loaded before it, which is the chain a `$' call reaches."
  (dispatch
   (append
    (list :event event
          :input input
          :core core
          :origin (if raised-by
                      (list :plugin (loaded-mod-name raised-by) :tier "user")
                      :engine)
          :hooks (hook-registry-select (mods-engine-registry engine) event raised-by)
          :api (lambda (hook clock)
                 (engine-api engine (registered-hook-mod hook) clock binding signal))
          :budget-ms (mods-engine-budget-ms engine)
          :catch-budget-ms (mods-engine-catch-budget-ms engine)
          :signal signal
          :report (lambda (line) (engine-report engine line))
          :now (mods-engine-now engine))
    (when validate-next (list :validate-next validate-next)))))

(defun engine-invoke (engine mod op input binding signal)
  "Turn one `$' call into its event and answer the host's value.

`tool.call' reaches the earlier mods once the host raises it from the tool
pipeline, not here as well, so its hook list is empty.  A hook or the host that
answers `{ deny }' fails the call with the reason; a hook that answers no object
at all is skipped by the chain, so the host's own answer is the fallback."
  (let* ((hooks (if (equal op "tool.call")
                    '()
                    (hook-registry-select (mods-engine-registry engine) op mod)))
         (result
           (dispatch
            (list :event op
                  :input input
                  :hooks hooks
                  :core (lambda (value)
                          (handler-case
                              (op-result-value
                               (op-core op value
                                        (list :mod mod :binding binding :signal signal
                                              :engine engine)
                                        (mods-engine-ops engine)
                                        (mods-engine-state engine)
                                        (mods-engine-state-key engine)
                                        :now (mods-engine-now engine)
                                        :sleep (mods-engine-sleep engine)))
                            (op-denied (condition)
                              (op-result-deny (op-denied-reason condition)))))
                  :origin (list :plugin (loaded-mod-name mod) :tier "user")
                  :api (lambda (hook clock)
                         (engine-api engine (registered-hook-mod hook) clock binding signal))
                  :budget-ms (mods-engine-budget-ms engine)
                  :catch-budget-ms (mods-engine-catch-budget-ms engine)
                  :signal signal
                  :report (lambda (line) (engine-report engine line))
                  :now (mods-engine-now engine)))))
    (finish-op op result)))

;;; ---------------------------------------------------------------------------
;;; Forgetting one session
;;; ---------------------------------------------------------------------------

(defun engine-forget-session (engine session-key)
  "Forget SESSION-KEY's `$.state' values and close the timers its events started."
  (remhash session-key (state-store-sessions (mods-engine-state engine)))
  (let ((prefix (format nil "~a~c" session-key (code-char 0))))
    (loop for key being the hash-keys of (mods-engine-timer-sets engine)
          using (hash-value timers)
          when (and (>= (length key) (length prefix))
                    (equal prefix (subseq key 0 (length prefix))))
            do (timer-set-close timers)
               (remhash key (mods-engine-timer-sets engine))))
  nil)
