;;;; engine.lisp --- op results, `$.state`, and the engine's own refusals
;;;;
;;;; Port of the state and op-result parts of
;;;; `packages/experimental/claude-code-mods/src/engine.ts': `OpDenied`, the
;;;; `{ value }' / `{ deny }' answer a mods API call settles with, the
;;;; `<plugin>\0<key>' state slot, and the per-session state store the engine owns.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The op answer is a plist
;;;;     `{ value }' is `(:value V)' and `{ deny }' is `(:deny "reason")'; a member's
;;;;     presence is MEMBER, not `in'.
;;;;   `$.state' is a store of hash tables
;;;;     `Map<string, Map<string, unknown>>' is a hash table from session key to a
;;;;     hash table of slots; the observers are the same functions.
;;;;   The timer host is not ported
;;;;     `TimerSet' and `$.clock.after/every' need a scheduler the port does not
;;;;     have yet; see log.md.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(define-condition op-denied (error)
  ((reason :initarg :reason :reader op-denied-reason))
  (:report (lambda (condition stream)
             (write-string (op-denied-reason condition) stream)))
  (:documentation
   "Raised by an engine behavior to answer a mods API call with `{ deny }'."))

(defun op-result-value (value)
  "The `{ value }' answer of one mods API call."
  (list :value value))

(defun op-result-deny (reason)
  "The `{ deny }' answer of one mods API call."
  (list :deny reason))

(defun %value-stated-p (answer)
  (not (null (member :value answer :test #'eq))))

(defun %deny-stated-p (answer)
  (not (null (member :deny answer :test #'eq))))

(defun finish-op (op answer)
  "Answer one mods API call from the chain's final ANSWER.

ANSWERS is the core's or a hook's object.  A hook that settled with something that
is neither `{ value }' nor `{ deny }' is refused, and a string deny becomes the
call's refusal — the original's two errors."
  (cond
    ((not (consp answer))
     (error "~a: a hook returned neither { value } nor { deny }" op))
    ((%deny-stated-p answer)
     (let ((reason (getf answer :deny)))
       (unless (stringp reason)
         (error "~a: a hook returned neither { value } nor { deny }" op))
       (error "~a refused: ~a" op reason)))
    ((%value-stated-p answer) (getf answer :value))
    (t (error "~a: a hook returned neither { value } nor { deny }" op))))

(defun %state-slot (plugin key)
  "The named `$.state' slot for PLUGIN and KEY: `PLUGIN<NUL>KEY'."
  (unless (and (stringp plugin) (stringp key))
    (error "$.state needs { plugin, key } strings"))
  (format nil "~a~c~a" plugin (code-char 0) key))

(defclass state-store ()
  ((sessions :initform (make-hash-table :test #'equal) :accessor state-store-sessions)
   (on-read :initarg :on-read :initform nil :accessor state-store-on-read)
   (on-written :initarg :on-written :initform nil :accessor state-store-on-written))
  (:documentation
   "Per-session `$.state`: one table per session key, one slot per plugin and key."))

(defun %session-table (store session-key)
  (or (gethash session-key (state-store-sessions store))
      (setf (gethash session-key (state-store-sessions store))
            (make-hash-table :test #'equal))))

(defun state-read (store session-key plugin key)
  "The value PLUGIN's `$.state' slot KEY holds for SESSION-KEY."
  (let ((slot (%state-slot plugin key)))
    (let ((observer (state-store-on-read store)))
      (when observer (funcall observer session-key slot)))
    (values (gethash slot (%session-table store session-key)) nil)))

(defun state-write (store session-key plugin key value)
  "Store VALUE in PLUGIN's `$.state' slot KEY for SESSION-KEY, and answer it."
  (let ((slot (%state-slot plugin key)))
    (setf (gethash slot (%session-table store session-key)) value)
    (let ((observer (state-store-on-written store)))
      (when observer (funcall observer session-key slot)))
    value))

;;; ---------------------------------------------------------------------------
;;; The host's op table
;;; ---------------------------------------------------------------------------

(defun %wire-field (object name)
  (nth-value 0 (json-object-field object name)))

(defun op-core (op input context ops state state-key &key now sleep)
  "Serve one host OP for INPUT in CONTEXT.

OPS is the deployment's own table (a function of the op name answering a served
function or NIL); STATE is the per-session `state-store'; STATE-KEY maps CONTEXT's
binding to the session key; NOW answers the current time in milliseconds; and
SLEEP is the wait seam `clock.sleep' uses, called with the milliseconds and the
context's signal.

A served op wins over every built-in.  The built-ins are exactly the original's
four: `state.get', `state.set', `clock.now', and `clock.sleep'.  Anything else is
refused by name, which is what a mod sees when it calls a `$' member whose host
op the deployment did not provide."
  (let ((served (and ops (funcall ops op))))
    (if served
        (funcall served input context)
        (let ((fields (or input '())))
          (cond
            ((equal op "state.get")
             (state-read state (funcall state-key (getf context :binding))
                         (%wire-field fields "plugin") (%wire-field fields "key")))
            ((equal op "state.set")
             (state-write state (funcall state-key (getf context :binding))
                          (%wire-field fields "plugin") (%wire-field fields "key")
                          (%wire-field fields "value"))
             nil)
            ((equal op "clock.now")
             (funcall now))
            ((equal op "clock.sleep")
             (let ((ms (%wire-field fields "ms")))
               (unless (and (numberp ms) (rationalp ms) (not (minusp ms)))
                 (error "$.clock.sleep needs a non-negative number of milliseconds"))
               (if sleep
                   (funcall sleep ms (getf context :signal))
                   nil)))
            (t (error "no implementation for ~a" op)))))))
