;;;; events.lisp --- the host's own event bus
;;;;
;;;; A bus belongs to one root scope and is inherited by every child scope, so
;;;; listeners registered anywhere below a root hear the same event names.  A
;;;; listener is owned by the fiber of the scope that registered it: the
;;;; disposer CONTEXT-ON returns removes it, and disposing that scope removes it
;;;; too, without touching listeners another scope owns.
;;;
;;;; Ordering is Cordis' ordering, because the dispatch modes depend on it:
;;;; appended listeners run in registration order, a prepended listener runs
;;;; before every appended one, and among prepended listeners the newest runs
;;;; first.

(in-package #:eikonal.harness.native.host)

(defstruct (hook (:constructor make-hook (&key listener owner)))
  "One registered listener and the fiber that owns its lifetime."
  (listener nil)
  (owner nil))

(defstruct (event-bus (:constructor make-event-bus))
  "The listeners of one host, keyed by canonical event name.

The lock serializes creation and mutation of the hook lists: a tool body can
emit from a worker thread while the driver registers or disposes a listener."
  (hooks (make-hash-table :test 'equal))
  (lock (sb-thread:make-mutex :name "native host event bus")))

(defun event-key (name)
  "Canonical hash key for the event NAME: a keyword.

A caller may spell an event as a keyword, a symbol of its own package, or a
string; all three reach the same listeners."
  (etypecase name
    (keyword name)
    (symbol (intern (symbol-name name) :keyword))
    (string (intern (string-upcase name) :keyword))))

(defun events-listeners (bus name)
  "The listener functions of BUS for NAME, in dispatch order."
  (let ((hooks (gethash (event-key name) (event-bus-hooks bus))))
    (mapcar #'hook-listener hooks)))

(defun events-add-hook (bus name listener &key owner prepend)
  "Register LISTENER for NAME on BUS, appending unless PREPEND is set.

Returns LISTENER.  The call is a single critical section so two writers cannot
link onto the same tail and lose one of the two listeners."
  (let* ((key (event-key name))
         (hook (make-hook :listener listener :owner owner)))
    (sb-thread:with-mutex ((event-bus-lock bus))
      (let ((hooks (gethash key (event-bus-hooks bus))))
        (setf (gethash key (event-bus-hooks bus))
              (if prepend
                  (cons hook hooks)
                  (nconc hooks (list hook))))))
    listener))

(defun events-remove-hook (bus name listener)
  "Remove the first listener EQ to LISTENER for NAME on BUS.

Answers T when one was removed.  Removing one hook and not every hook with the
same callback is deliberate: registering one function twice owns two listeners,
and each disposer must take back the one it created."
  (let* ((key (event-key name))
         (removed nil))
    (sb-thread:with-mutex ((event-bus-lock bus))
      (let* ((hooks (gethash key (event-bus-hooks bus)))
             (remaining (remove listener hooks :key #'hook-listener
                                              :test #'eq :count 1)))
        (when (/= (length remaining) (length hooks))
          (setf (gethash key (event-bus-hooks bus)) remaining)
          (setf removed t))))
    removed))

(defun events-dispatch (bus mode name args context)
  "The listener functions of BUS for NAME, in dispatch order.

MODE, ARGS, and CONTEXT are accepted for parity with the Cordis dispatch
signature — MODE names :EMIT, :PARALLEL, or :WATERFALL; a host has no per-context
filter, so none of the three changes the answer.  A caller that wants to run the
listeners itself (an event interceptor, for example) uses this rather than
CONTEXT-EMIT."
  (declare (ignore mode args context))
  (events-listeners bus name))

(defun events-clear (bus)
  "Forget every listener of BUS.  Used by a host whose root is being torn down
when a listener's own disposer is missing; ordinary disposal does not need it."
  (sb-thread:with-mutex ((event-bus-lock bus))
    (clrhash (event-bus-hooks bus)))
  nil)
