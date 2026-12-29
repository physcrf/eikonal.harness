;;;; service.lisp --- the service object and its four lifecycle functions
;;;;
;;;; A service is a CLOS instance whose dependencies arrived as constructor
;;;; arguments (I3 of docs/native-architecture.md).  The context assigns the
;;;; owner and the active flag; everything else is the author's slots.

(in-package #:eikonal.harness.native.service)

(defclass service ()
  ((name :initarg :name :accessor service-name)
   (dependencies :initarg :dependencies :initform '()
                 :reader service-dependencies)
   (owner :initarg :owner :initform nil :accessor service-owner)
   (active-p :initform nil :accessor service-active-p))
  (:documentation
   "One unit of the composition.

NAME is the key the context registers it under; DEPENDENCIES are the names it
needs started first.  OWNER is the context that registered it, assigned there so
an ACTIVATE method can reach its siblings through CONTEXT-SERVICE rather than a
global registry."))

(defun service-p (value)
  "Whether VALUE is a SERVICE."
  (typep value 'service))

(defgeneric activate (service)
  (:documentation
   "Start SERVICE.  The context calls this in dependency order.

An implementation registers what it provides, opens what it owns, and returns.
Signalling here fails the whole start: the context deactivates whatever started
before it.")
  (:method ((service service))
    (declare (ignore service))
    (values)))

(defgeneric deactivate (service)
  (:documentation
   "Stop SERVICE.  The context calls this in reverse dependency order.

The method must be safe to call after a partial ACTIVATE: the context uses it to
roll back a failed start.")
  (:method ((service service))
    (declare (ignore service))
    (values)))

;;; ---------------------------------------------------------------------------
;;; Disposable services
;;; ---------------------------------------------------------------------------
;;;
;;; A service that registers effects owns their disposers.  The mixin keeps the
;;; list and drains it newest-first, so a subclass states only what it
;;; registers; a subclass with extra teardown calls CALL-NEXT-METHOD where the
;;; drain belongs.

(defclass disposable-service-mixin ()
  ((disposers :initform '() :accessor service-disposers))
  (:documentation
   "The disposers one service owns, newest first.

A service that inherits this mixin records every registration with
SERVICE-ADD-DISPOSER (or SERVICE-ADD-DISPOSERS) and does not write its own
DEACTIVATE unless it has teardown beyond the drain.  ACTIVATE clears the list
first, and the default DEACTIVATE runs it in reverse registration order and
empties it, so a partial activation rolls back cleanly and a reload starts from
an empty list."))

(defun service-add-disposer (service disposer)
  "Record DISPOSER on SERVICE, newest first, and answer it.

The list is drained newest-first by DEACTIVATE, which is the reverse of the
registration order."
  (push disposer (service-disposers service))
  disposer)

(defun service-add-disposers (service disposers)
  "Record every DISPOSER on SERVICE in list order, newest first.

Answers SERVICE.  This is the list-shaped form a REGISTER-* helper uses when it
answers several disposers at once."
  (dolist (disposer disposers)
    (service-add-disposer service disposer))
  service)

(defun service-remove-disposer (service disposer)
  "Remove DISPOSER from SERVICE's list without running it; answer SERVICE.

For a disposer that must unregister itself before running its teardown (a timer
that fires, is disposed, and is drained by DEACTIVATE must not cancel twice)."
  (setf (service-disposers service)
        (delete disposer (service-disposers service) :test #'eq))
  service)

(defun service-clear-disposers (service)
  "Drop every recorded disposer without running it; answer SERVICE.

Used by custom DEACTIVATE methods that drain the list themselves (to collect
failures) and by an ACTIVATE that replaces a rollback-only registration with the
final ordered list."
  (setf (service-disposers service) '())
  service)

(defmethod activate :before ((service disposable-service-mixin))
  (setf (service-disposers service) '()))

(defmethod deactivate ((service disposable-service-mixin))
  "Run every disposer SERVICE owns, newest first, then empty the list.

Every disposer runs even when an earlier one signals; the first failure is
re-signalled after the drain (the reverse-teardown rule the whole port follows)."
  (let ((disposers (shiftf (service-disposers service) '()))
        (failure nil))
    (dolist (dispose disposers)
      (handler-case (funcall dispose)
        (error (condition)
          (unless failure (setf failure condition)))))
    (when failure (error failure)))
  (values))

(defgeneric migrate-state (service)
  (:documentation
   "Carry SERVICE's live state across a RELOAD-SERVICE.

Called between DEACTIVATE and ACTIVATE, so the new behaviour sees the old state.
The default does nothing.")
  (:method ((service service))
    (declare (ignore service))
    (values)))

(defgeneric reload-service (service)
  (:documentation
   "Deactivate, migrate, and activate SERVICE in place.

The object identity is preserved on purpose: a dependent that captured the
instance keeps working, and nothing has to re-resolve a name.")
  (:method ((service service))
    (unless (service-active-p service)
      (error 'service-not-active :service (service-name service)))
    ;; The flag is cleared before DEACTIVATE, not after ACTIVATE: a reload that
    ;; fails at either step must not leave a stopped or half-mounted instance
    ;; advertised as active.  The failure re-signals; the caller can retry the
    ;; reload or stop the tree, and a dependent sees the truthful inactive state
    ;; in the meantime.
    (setf (service-active-p service) nil)
    (deactivate service)
    (migrate-state service)
    (activate service)
    (setf (service-active-p service) t)
    service))

(defgeneric service-dependency-names (service-class)
  (:documentation
   "The service names SERVICE-CLASS declares it requires.

SERVICE-CLASS is the service class's name symbol.  The answer is class metadata
for a composition that must schedule a node before any instance exists; an
instance's own SERVICE-DEPENDENCIES remains what the context orders on.")
  (:method ((service-class t))
    (declare (ignore service-class))
    '()))

(defun %check-service-dependency-names (service-class names)
  "Answer NAMES after refusing a class dependency declaration that is not a list
of service names (symbols or strings)."
  (unless (and (listp names)
               (every (lambda (name) (or (symbolp name) (stringp name))) names))
    (error "service ~s :requires must evaluate to a list of service names; got ~s"
           service-class names))
  (copy-list names))

(defmacro define-service
    (name (&key (dependencies '()) requires documentation (mixins '()))
     &body slots)
  "Define NAME as a SERVICE subclass, plus a MAKE-NAME constructor.

DEPENDENCIES are the service names that must start first, written as one name or
a list; the context checks that each is registered and orders the start
accordingly.  MIXINS are additional superclasses before SERVICE, written as one
symbol or a list; DISPOSABLE-SERVICE-MIXIN is the one a service that records
registrations uses.  SLOTS are ordinary DEFCLASS slots — either each slot as
its own body form or one list of slots — and the constructor passes INITARGS
straight through, so a dependency is injected like this:

    (define-service todo-tool (:dependencies :store)
      ((store :initarg :store :reader todo-tool-store)))

    (make-todo-tool :store store-service)

REQUIRES is an optional form evaluated when this class definition loads to a list
of service names.  It is class metadata read by SERVICE-DEPENDENCY-NAMES for
compositions that schedule a service before any instance exists.  It does not
populate an instance's DEPENDENCIES, which remains this macro's :DEPENDENCIES
initarg default or what a node passes explicitly."
  (let* ((constructor (intern (format nil "MAKE-~a" (symbol-name name))
                              (symbol-package name)))
         (names (if (and dependencies (not (consp dependencies)))
                    (list dependencies)
                    dependencies))
         (mixin-names (cond ((null mixins) '())
                            ((consp mixins) mixins)
                            (t (list mixins))))
         (slot-specs (cond ((null slots) '())
                           ((and (= 1 (length slots)) (null (first slots))) '())
                           ((and (= 1 (length slots))
                                 (consp (first slots))
                                 (consp (first (first slots))))
                            (first slots))
                           (t slots))))
    (unless (symbolp name)
      (error "DEFINE-SERVICE: NAME must be a symbol; got ~s" name))
    (dolist (mixin mixin-names)
      (unless (symbolp mixin)
        (error "DEFINE-SERVICE ~s: :MIXINS members must be symbols; got ~s"
               name mixin)))
    (dolist (dependency names)
      (unless (symbolp dependency)
        (error "DEFINE-SERVICE ~s: :DEPENDENCIES members must be symbols; got ~s"
               name dependency)))
    `(progn
       (defclass ,name ,(append mixin-names '(service))
         ,slot-specs
         (:default-initargs :name ,(intern (symbol-name name) :keyword)
                            :dependencies ',names)
         (:documentation
          ,(or documentation
               (format nil "Native service ~a (dependencies: ~a)."
                       name (if names
                                (format nil "~{~a~^, ~}" names)
                                "none")))))
       ,@(cond
           (requires
            `((let ((dependency-names
                      (%check-service-dependency-names ',name ,requires)))
                (defmethod service-dependency-names ((service-class (eql ',name)))
                  (copy-list dependency-names)))))
           (names
            `((let ((dependency-names
                      (%check-service-dependency-names ',name ',names)))
                (defmethod service-dependency-names ((service-class (eql ',name)))
                  (copy-list dependency-names))))))
       (defun ,constructor (&rest initargs)
         ,(format nil "Construct a ~a from INITARGS." name)
         (apply #'make-instance ',name initargs))
       ',name)))
