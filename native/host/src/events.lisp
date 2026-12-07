;;;; events.lisp --- the host's own event bus
;;;;
;;;; A bus belongs to one root scope and is inherited by every child scope, so
;;;; listeners registered anywhere below a root hear the same event names.  A
;;;; listener is owned by the fiber of the scope that registered it: the
;;;; disposer CONTEXT-ON returns removes it, and disposing that scope removes it
;;;; too, without touching listeners another scope owns.
;;;
;;;; Ordering is fixed, because the dispatch modes depend on it:
;;;; appended listeners run in registration order, a prepended listener runs
;;;; before every appended one, and among prepended listeners the newest runs
;;;; first.

(in-package #:eikonal.harness.native.host)

;;; ---------------------------------------------------------------------------
;;; Domain types (P5; see docs/type-conventions.md)
;;; ---------------------------------------------------------------------------
;;; These are the only spellings this package's boundary admits.  A caller may
;;; name an event as a keyword, a symbol of its own package, or a string, which
;;; is why the name type is the union rather than KEYWORD: narrowing it would be
;;; a behavior change, not a type declaration.

(deftype event-name ()
  "A caller's spelling of an event name: a keyword or other symbol."
  'symbol)

(deftype event-listener ()
  "A callback the event bus can FUNCALL: a function designator, not NIL."
  '(or function symbol))

(declaim
 (ftype (function (event-name) keyword) event-key)
 (ftype (function (event-bus event-name) list) events-listeners)
 (ftype (function (event-bus event-name event-listener
                   &key (:owner t) (:context t) (:global t) (:prepend t))
                  event-listener)
         events-add-hook)
 (ftype (function (event-bus event-name t) boolean) events-remove-hook)
 (ftype (function (event-bus keyword event-name list t) list) events-dispatch)
 (ftype (function (event-bus event-name list t) null) events-emit)
 (ftype (function (event-bus) null) events-clear))

(defstruct (hook (:constructor make-hook (&key listener owner context global)))
  "One registered listener, the fiber that owns it, and the scope it belongs to."
  (listener nil)
  (owner nil)
  (context nil)
  (global nil))

(defstruct (event-bus (:constructor make-event-bus))
  "The listeners of one host, keyed by canonical event name.

The lock serializes creation and mutation of the hook lists: a tool body can
emit from a worker thread while the driver registers or disposes a listener."
  (hooks (make-hash-table :test 'equal))
  (lock (sb-thread:make-mutex :name "native host event bus")))

(declaim (inline event-key))

(defun event-key (name)
  "Canonical hash key for the event NAME: a keyword.

A caller spells an event as a keyword or a symbol of its own package; both reach
the same listeners. Strings are refused (RH1.2): interning arbitrary runtime text
into the keyword package is both a memory leak and an invisible event namespace."
  (declare (optimize (speed 3) (safety 1))
           (type event-name name))
  (etypecase name
    (keyword name)
    (symbol (intern (symbol-name name) :keyword))))

(defun %listeners (bus key)
  "The listener functions registered under the canonical KEY, in dispatch order.

The key-taking half of EVENTS-LISTENERS, so a dispatcher that already normalized
its name does not intern the same keyword again."
  (declare (optimize (speed 3) (safety 1))
           (type event-bus bus)
           (type keyword key))
  (let ((hooks (gethash key (event-bus-hooks bus))))
    (declare (type list hooks))
    (mapcar #'hook-listener hooks)))

(defun events-listeners (bus name)
  "The listener functions of BUS for NAME, in dispatch order."
  (declare (optimize (speed 3) (safety 1))
           (type event-bus bus)
           (type event-name name))
  (check-type bus event-bus)
  (check-type name event-name)
  (%listeners bus (event-key name)))

(defun events-add-hook (bus name listener &key owner context global prepend)
  "Register LISTENER for NAME on BUS, appending unless PREPEND is set.

CONTEXT is the scope the listener belongs to, which the dispatching scope's
filter is applied to.  GLOBAL bypasses that filter.  Returns LISTENER.  The call
is a single critical section so two writers cannot link onto the same tail and
lose one of the two listeners."
  (declare (optimize (speed 3) (safety 1))
           (type event-bus bus)
           (type event-name name)
           (type event-listener listener))
  (check-type bus event-bus)
  (check-type name event-name)
  (check-type listener event-listener)
  (let* ((key (event-key name))
         (hook (make-hook :listener listener :owner owner
                          :context context :global global)))
    (sb-thread:with-mutex ((event-bus-lock bus))
      (let ((hooks (gethash key (event-bus-hooks bus))))
        ;; APPEND, not NCONC: a dispatch walks the published hook list in place
        ;; (EVENTS-EMIT), so a registration must not extend the spine a running
        ;; dispatch already holds.  Registration is cold and dispatch is hot; the
        ;; copy is what makes the in-place walk a snapshot.
        (setf (gethash key (event-bus-hooks bus))
              (if prepend
                  (cons hook hooks)
                  (append hooks (list hook))))))
    listener))

(defun events-remove-hook (bus name listener)
  "Remove the first listener EQ to LISTENER for NAME on BUS.

Answers T when one was removed.  Removing one hook and not every hook with the
same callback is deliberate: registering one function twice owns two listeners,
and each disposer must take back the one it created."
  (declare (optimize (speed 3) (safety 1))
           (type event-bus bus)
           (type event-name name)
           (type event-listener listener))
  (check-type bus event-bus)
  (check-type name event-name)
  (check-type listener event-listener)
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

(defun %internal-event-p (name &optional (key (event-key name)))
  "Whether NAME is one of the framework's own diagnostic events.

The test is the `internal/' prefix, matched case-insensitively on the canonical
key; the bus checks it before it emits `internal/dispatch'.  KEY is the
already-normalized name when the caller has one."
  (declare (optimize (speed 3) (safety 1))
           (type event-name name)
           (type keyword key))
  (let ((string (symbol-name key)))
    (and (>= (length string) 9)
         (string-equal string "INTERNAL/" :end1 9))))

(defun %admitted-listeners (bus name context &optional (key (event-key name)))
  "The listeners of BUS for NAME that CONTEXT admits, in dispatch order.

A listener is admitted when it is GLOBAL, when the dispatching scope has no
filter, or when that filter admits the listener's own scope.  A hook registered
without a scope (the direct EVENTS-ADD-HOOK call) is passed NIL, which the scope
filters read as untagged and admit.

KEY is NAME's canonical keyword when the caller already computed it."
  (declare (optimize (speed 3) (safety 1))
           (type event-bus bus)
           (type event-name name)
           (type keyword key))
  (let ((filter (and context (context-filter context))))
    (declare (type (or null function) filter))
    (if (null filter)
        (%listeners bus key)
        (loop for hook in (gethash key (event-bus-hooks bus))
              when (or (hook-global hook)
                       (funcall filter (hook-context hook)))
                collect (hook-listener hook)))))

(defun %map-hooks (bus key context function)
  "Call FUNCTION on each admitted hook under KEY, in dispatch order.

The scope filter is applied per hook, exactly as %ADMITTED-LISTENERS applies it
when it builds a list; no list is built here."
  (declare (optimize (speed 3) (safety 1))
           (type event-bus bus)
           (type keyword key)
           (type function function))
  (let ((filter (and context (context-filter context)))
        (hooks (gethash key (event-bus-hooks bus))))
    (declare (type (or null function) filter)
             (type list hooks))
    (if (null filter)
        (dolist (hook hooks)
          (funcall function hook))
        (dolist (hook hooks)
          (when (or (hook-global hook)
                    (funcall filter (hook-context hook)))
            (funcall function hook)))))
  nil)

(defun events-emit (bus name arguments context)
  "Emit NAME from BUS synchronously, spreading ARGUMENTS over each listener.

The emit-mode fast path.  EVENTS-DISPATCH answers the admitted listener list,
which is what callers that run the listeners themselves need; a plain emit would
allocate that list on every dispatch, so this walks the published hooks in place
instead.  The hook lists are persistent — EVENTS-ADD-HOOK copies rather than
NCONC's — so the walk sees the same snapshot EVENTS-DISPATCH would take, and a
listener that registers or disposes one during the walk does not change it.

Answers NIL, as CONTEXT-EMIT does; a listener's error propagates."
  (declare (optimize (speed 3) (safety 1))
           (type event-bus bus)
           (type event-name name)
           (type list arguments))
  (check-type bus event-bus)
  (check-type name event-name)
  (check-type arguments list)
  (let ((key (event-key name)))
    (unless (%internal-event-p name key)
      (flet ((diagnose (hook)
               (funcall (hook-listener hook) :emit name arguments context)))
        (declare (dynamic-extent #'diagnose))
        (%map-hooks bus (event-key 'internal/dispatch) context #'diagnose)))
    (flet ((call (hook)
             (apply (hook-listener hook) arguments)))
      (declare (dynamic-extent #'call))
      (%map-hooks bus key context #'call)))
  nil)

(defun events-dispatch (bus mode name args context)
  "The listener functions of BUS for NAME that CONTEXT admits, in dispatch order.

Before resolving a non-internal event, the bus emits `internal/dispatch' with
`(MODE NAME ARGS CONTEXT)', the framework diagnostic every dispatch carries; an
`internal/' event does not recurse.  MODE and ARGS are otherwise accepted for
compatibility with the published dispatch signature.

A caller that wants to run the listeners itself (an event interceptor, for
example) uses this rather than CONTEXT-EMIT."
  (declare (optimize (speed 3) (safety 1))
           (type event-bus bus)
           (type keyword mode)
           (type event-name name)
           (type list args))
  (check-type bus event-bus)
  (check-type name event-name)
  (let ((key (event-key name)))
    (unless (%internal-event-p name key)
      (dolist (callback (%admitted-listeners
                         bus 'internal/dispatch context
                         (event-key 'internal/dispatch)))
        (funcall callback mode name args context)))
    (%admitted-listeners bus name context key)))

(defun events-clear (bus)
  "Forget every listener of BUS.  Used by a host whose root is being torn down
when a listener's own disposer is missing; ordinary disposal does not need it."
  (declare (optimize (speed 3) (safety 1))
           (type event-bus bus))
  (check-type bus event-bus)
  (sb-thread:with-mutex ((event-bus-lock bus))
    (clrhash (event-bus-hooks bus)))
  nil)
