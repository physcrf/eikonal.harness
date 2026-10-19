;;;; module.lisp --- mod registration and the ordered hook registry
;;;;
;;;; Port of the `HookRegistry' class in
;;;; `packages/experimental/claude-code-mods/src/module.ts': one mod's
;;;; `register(on, options)' produces its registrations, and the registry keeps
;;;; every `on' registration in one ordered list that dispatch selects from.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Mods and hooks are structures
;;;;     `LoadedMod' and `RegisteredHook' are readonly records in the original, one
;;;;     of whose members (`reported') is a mutable set.  Structures name the
;;;;     members and carry the mutable slot.
;;;;   The registry is a class with functions
;;;;     `HookRegistry''s methods are functions here, because the registry is a
;;;;     plain object with two lists and no service identity.
;;;;   The `reported' set is a list
;;;;     Upstream uses a Set keyed by failure kind; the kinds are strings, and a
;;;;     list compared with EQUAL carries the same membership.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defstruct (loaded-mod
            (:constructor make-loaded-mod
                (&key name version root options (order 0))))
  "One loaded mod: its identity, the directory it ships in, and its load order."
  (name "" :read-only t)
  (version nil :read-only t)
  (root "" :read-only t)
  (options '() :read-only t)
  (order 0 :read-only t))

(defstruct (registered-hook
            (:constructor make-registered-hook
                (&key mod event matcher hook catch-handler)))
  "One `on(...)' registration."
  (mod nil :read-only t)
  (event "" :read-only t)
  (matcher nil :read-only t)
  (hook nil :read-only t)
  ;; The generated accessors are REGISTERED-HOOK-CATCH-HANDLER and
  ;; REGISTERED-HOOK-REPORTED; both are mutable, as upstream's are.
  (catch-handler nil)
  (reported '()))

(defclass hook-registry ()
  ((hooks :initform '() :accessor hook-registry-hooks)
   (mods :initform '() :accessor hook-registry-mods))
  (:documentation
   "Mods ordered by load; hooks ordered by mod, then by registration."))

(defun hook-registry-list (registry)
  "REGISTRY's loaded mods in load order."
  (hook-registry-mods registry))

(defun hook-registry-add (registry mod hooks)
  "Add MOD and its HOOKS; a mod of the same name must be removed first."
  (when (some (lambda (loaded) (equal (loaded-mod-name loaded) (loaded-mod-name mod)))
              (hook-registry-mods registry))
    (error "hooks module ~a not loaded: another plugin of that name loads first"
           (loaded-mod-name mod)))
  (setf (hook-registry-mods registry)
        (append (hook-registry-mods registry) (list mod)))
  (setf (hook-registry-hooks registry)
        (append (hook-registry-hooks registry) (coerce hooks 'list)))
  nil)

(defun hook-registry-remove (registry name)
  "Drop the mod named NAME and its hooks."
  (let ((index (position name (hook-registry-mods registry)
                         :key #'loaded-mod-name :test #'equal)))
    (when index
      (let ((mod (nth index (hook-registry-mods registry))))
        (setf (hook-registry-mods registry)
              (append (subseq (hook-registry-mods registry) 0 index)
                      (subseq (hook-registry-mods registry) (1+ index))))
        (setf (hook-registry-hooks registry)
              (remove mod (hook-registry-hooks registry)
                      :key #'registered-hook-mod :test #'eq)))))
  nil)

(defun hook-registry-select (registry event &optional raised-by)
  "Hooks whose pattern selects EVENT, outermost first.

When RAISED-BY names the mod whose API call became the event, only mods loaded
before it see the event.  Matchers are evaluated at run time, not here."
  (stable-sort
   (remove-if-not
    (lambda (hook)
      (and (or (null raised-by)
               (< (loaded-mod-order (registered-hook-mod hook))
                  (loaded-mod-order raised-by)))
           (event-matches (registered-hook-event hook) event)))
    (copy-list (hook-registry-hooks registry)))
   #'< :key (lambda (hook) (loaded-mod-order (registered-hook-mod hook)))))

(defun hook-registry-unserved (registry mod served)
  "The engine events MOD hooks by exact name that SERVED does not include.

Answers the names in registration order, each once."
  (let ((names '()))
    (dolist (hook (hook-registry-hooks registry))
      (when (and (eq (registered-hook-mod hook) mod)
                 (member (registered-hook-event hook) +engine-events+ :test #'equal)
                 (not (member (registered-hook-event hook) served :test #'equal))
                 (not (member (registered-hook-event hook) names :test #'equal)))
        (push (registered-hook-event hook) names)))
    (nreverse names)))

;;; ---------------------------------------------------------------------------
;;; Loading one mod's registrations
;;; ---------------------------------------------------------------------------

(defun %hook-object-p (value)
  "Whether VALUE can be a hook matcher: a non-empty object, not an array."
  (and (consp value) (not (stringp value)) t))

(defun create-on (mod)
  "Build the `on' one `register' call receives and collect its registrations.

Answers `(values ON HOOKS-READER)'.  HOOKS-READER is a function of no arguments
answering the registrations made so far, because a `register' keeps registering
after this call returns.  Validation follows Claude Code: the event name must
be a known name or glob, the handler must be a function, a matcher must be an
object, and one event may be registered without a matcher only once.  ON answers
the `(:catch ...)' registration object the mod attaches a handler through."
  (let ((hooks '())
        (unmatched '()))
    (labels
        ((on (event &optional matcher-or-hook maybe-hook)
           (unless (stringp event)
             (error "~a: the event name passed to on() is not a string literal"
                    (loaded-mod-name mod)))
           (unless (is-event-pattern event)
             (error "~a: ~s is not an event" (loaded-mod-name mod) event))
           (let ((handler (if maybe-hook maybe-hook matcher-or-hook))
                 (matcher (when maybe-hook matcher-or-hook)))
             (unless (functionp handler)
               (error "~a: on(~s) needs a hook function" (loaded-mod-name mod) event))
             (when (and maybe-hook (not (%hook-object-p matcher)))
               (error "~a: on(~s) matcher must be an object" (loaded-mod-name mod) event))
             (unless maybe-hook
               (when (member event unmatched :test #'equal)
                 (error "~a: on(~s) is registered twice without a matcher"
                        (loaded-mod-name mod) event))
               (push event unmatched))
             (let ((registered (make-registered-hook
                                :mod mod :event event :matcher matcher :hook handler)))
               (push registered hooks)
               (list :catch
                     (lambda (catch-handler)
                       (unless (functionp catch-handler)
                         (error "~a: on(~s).catch needs a handler function"
                                (loaded-mod-name mod) event))
                       (setf (registered-hook-catch-handler registered) catch-handler)
                       nil))))))
      (values #'on (lambda () (nreverse hooks))))))

(defun register-mod (definition order)
  "Run one mod's `register' and collect its hooks.

Answers `(values MOD HOOKS)'.  A `register' that throws fails the mod with the
engine's wording, and the caller decides whether the session continues without
it."
  (let ((name (getf definition :name)))
    (unless (%plugin-name-p name)
      (error "mod ~s not loaded: a plugin name uses letters, digits, _ and - only" name))
    (let ((mod (make-loaded-mod :name name
                                :version (getf definition :version)
                                :root (or (getf definition :root) (uiop:getcwd))
                                :options (copy-list (or (getf definition :options) '()))
                                :order order)))
      (multiple-value-bind (on hooks-of) (create-on mod)
        (handler-case (funcall (getf definition :register) on (loaded-mod-options mod))
          (error (condition)
            (error "~a: hooks module did not load: register threw ~a" name condition)))
        (values mod (funcall hooks-of))))))
