;;;; testkit.lisp --- the case-facing kit: load mods, raise events, answer stubs
;;;;
;;;; Port of `testing.ts' minus its `$' raisers: a kit loads mod definitions into
;;;; an engine, registers stubs that answer in the engine's place beneath every
;;;; mod, raises events through the hooks, and collects the engine's diagnostic
;;;; lines for a case to assert on.
;;;;
;;;; Differences from the original:
;;;;   A stub answers the ENGINE's core, not a hook
;;;;     The original registers one listener per stub beneath every mod.  A Lisp
;;;;     case needs no hook object for that: the kit raises through the mods and
;;;;     lets its core consult the stub table, which is the same position in the
;;;;     chain with less machinery.
;;;;   `$' is built for the raising mod
;;;;     A stub receives the `$' of the event it answers, so `$.ui.log' and
;;;;     `$.state' work from a stub exactly as from a mod.
;;;;   The `$'-shaped raisers and `mock' are functions here
;;;;     `$`tool.call(...)` etc. are plist-input functions; the `mock' namespace is
;;;;     MOCK-STORE, MOCK-ENV, and MOCK-CLOCK, because a Lisp package has no
;;;;     object literal to hang them on.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defparameter +default-engine-answers+
  (list (cons "session.start" (lambda (input) (list "cwd" (json-object-field input "cwd"))))
        (cons "session.end" (lambda (input) (list "sessionId" (json-object-field input "sessionId"))))
        (cons "turn.start" (lambda (input) (list "turnId" (json-object-field input "turnId"))))
        (cons "turn.complete" (lambda (input) (declare (ignore input)) (list "text" "")))
        (cons "prompt.submit"
              (lambda (input)
                (let ((context (json-object-field input "context")))
                  (append (list "text" (json-object-field input "text"))
                          (when context (list "context" context))))))
        (cons "command.run" (lambda (input) (declare (ignore input)) '()))
        (cons "ui.render" (lambda (input) (declare (ignore input)) nil)))
  "The engine's default answer per event, mirroring Claude Code's test kit.")

(defstruct (mod-test-kit
            (:constructor %make-mod-test-kit (&key engine)))
  "One loaded kit: an engine, the stubs beneath it, and the reports it collected."
  (engine nil)
  (stubs (make-hash-table :test #'equal))
  (reports '()))

(defun kit-reports (kit)
  "The diagnostic lines the engine reported, newest first."
  (mod-test-kit-reports kit))

(defun %kit-report (kit line)
  (push line (mod-test-kit-reports kit)))

(defun make-test-kit (&key mods options (budget-ms 5000))
  "Load MODS into a fresh engine and answer the kit.

MODS are mod definitions, loaded in chain order.  OPTIONS is a plist keyed by a
mod's name answering the option plist that overrides the mod's own userConfig."
  (let* ((kit (%make-mod-test-kit))
         (engine (make-mods-engine
                  :budget-ms budget-ms
                  :report (lambda (line) (%kit-report kit line))
                  ;; A stub named for a mods API call answers the engine's own
                  ;; behavior, which is where `engine-invoke' looks for it.
                  :ops (lambda (op)
                         (let ((stub (gethash op (mod-test-kit-stubs kit))))
                           (when stub
                             (lambda (input context)
                               (declare (ignore context))
                               (let ((answer (funcall stub nil input)))
                                 (when (and (consp answer) (member :deny answer))
                                   (op-denied (getf answer :deny)))
                                 (if (consp answer) (getf answer :value) answer)))))))))
    (setf (mod-test-kit-engine kit) engine)
    (dolist (definition mods)
      (let* ((name (getf definition :name))
             (overlay (getf options name)))
        (engine-add engine
                    (if overlay
                        (append definition (list :options overlay))
                        definition))))
    kit))

(defun kit-mods (kit)
  "The loaded mods in chain order."
  (hook-registry-list (mods-engine-registry (mod-test-kit-engine kit))))

(defun kit-on (kit event stub)
  "Register STUB as the answer for EVENT beneath every mod.

STUB is a function of `(api input)'; answers either a wire value, or a plist with
`:value'/`:deny' for a mods API call."
  (setf (gethash event (mod-test-kit-stubs kit)) stub)
  nil)

(defparameter +kit-mod+
  (make-loaded-mod :name "test-kit" :order -1)
  "The mod a kit stub's `$' is bound to; a stub belongs to no loaded mod.")

(defun %kit-answer (kit event input origin)
  "Answer one event from the stub table, the defaults, or the engine's refusal."
  (declare (ignore origin))
  (let ((stub (gethash event (mod-test-kit-stubs kit))))
    (if stub
        (funcall stub
                 (engine-api (mod-test-kit-engine kit) +kit-mod+ nil '() nil)
                 input)
        (let ((default (cdr (assoc event +default-engine-answers+ :test #'equal))))
          (if default
              (funcall default input)
              (error "no implementation for ~a" event))))))

(defun kit-raise (kit event input &key (origin nil) binding signal)
  "Raise EVENT through the mods, answering what the hooks or the kit's stub answered."
  (engine-raise (mod-test-kit-engine kit) event input
                (lambda (value) (%kit-answer kit event value origin))
                :binding binding :signal signal))

(defun kit-invoke (kit op input &key (mod +kit-mod+) binding signal)
  "Raise one `$' call as MOD and answer its value, through the kit's stubs.

MOD defaults to the kit's own placeholder, which is the mod a stub's call is
attributed to; a case that cares about chain attribution passes the real one."
  (engine-invoke (mod-test-kit-engine kit) mod op input binding signal))

(defun kit-dispose (kit)
  "Close every mod timer and drop the loaded mods."
  (let ((engine (mod-test-kit-engine kit)))
    (loop for key being the hash-keys of (mods-engine-timer-sets engine)
          do (timer-set-close (gethash key (mods-engine-timer-sets engine))))
    (loop for mod in (kit-mods kit)
          do (engine-remove engine (loaded-mod-name mod)))
    nil))

;;; ---------------------------------------------------------------------------
;;; The `mock' namespace
;;; ---------------------------------------------------------------------------

(defun mock-store (kit &optional initial)
  "Answer `$.store' from an in-memory table, answering the live table.

INITIAL is a plist of key/value entries the store starts with."
  (let ((saved (make-hash-table :test #'equal)))
    (loop for (key value) on initial by #'cddr
          do (setf (gethash key saved) value))
    (kit-on kit "store.get" (lambda (api input)
                              (declare (ignore api))
                              (list :value (gethash (json-object-field input "key") saved))))
    (kit-on kit "store.set" (lambda (api input)
                              (declare (ignore api))
                              (setf (gethash (json-object-field input "key") saved)
                                    (json-object-field input "value"))
                              (list :value nil)))
    (kit-on kit "store.delete" (lambda (api input)
                                 (declare (ignore api))
                                 (remhash (json-object-field input "key") saved)
                                 (list :value nil)))
    (kit-on kit "store.keys" (lambda (api input)
                               (declare (ignore api input))
                               (list :value (coerce (loop for key being the hash-keys of saved
                                                          collect key)
                                                    'vector))))
    saved))

(defun mock-env (kit &optional variables)
  "Answer `$.env.get' from VARIABLES and record `$.env.set' writes, answering the table."
  (let ((env (make-hash-table :test #'equal)))
    (loop for (name value) on variables by #'cddr
          do (setf (gethash name env) value))
    (kit-on kit "env.get" (lambda (api input)
                            (declare (ignore api))
                            (list :value (gethash (json-object-field input "name") env))))
    (kit-on kit "env.set" (lambda (api input)
                            (declare (ignore api))
                            (setf (gethash (json-object-field input "name") env)
                                  (json-object-field input "value"))
                            (list :value nil)))
    env))

(defun mock-clock (kit &optional (start-at 0))
  "Answer `$.clock.now' from a settable instant and advance it on `$.clock.sleep'.

Answers a plist `(:NOW <cons> :ADVANCE <function>)' whose car holds the instant."
  (let ((now (list start-at)))
    (kit-on kit "clock.now" (lambda (api input)
                              (declare (ignore api input))
                              (list :value (car now))))
    (kit-on kit "clock.sleep" (lambda (api input)
                                (declare (ignore api))
                                (incf (car now) (json-object-field input "ms"))
                                (list :value nil)))
    (list :now now
          :advance (lambda (ms) (incf (car now) ms)))))
