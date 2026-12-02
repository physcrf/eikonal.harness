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
    (deactivate service)
    (migrate-state service)
    (activate service)
    service))

(defmacro define-service (name (&key (dependencies '()) documentation) &body slots)
  "Define NAME as a SERVICE subclass, plus a MAKE-NAME constructor.

DEPENDENCIES are the service names that must start first, written as one name or
a list; the context checks that each is registered and orders the start
accordingly.  SLOTS are ordinary DEFCLASS slots — either each slot as its own
body form or one list of slots — and the constructor passes INITARGS straight
through, so a dependency is injected like this:

    (define-service todo-tool (:dependencies :store)
      ((store :initarg :store :reader todo-tool-store)))

    (make-todo-tool :store store-service)"
  (let* ((constructor (intern (format nil "MAKE-~a" (symbol-name name))
                              (symbol-package name)))
         (names (if (and dependencies (not (consp dependencies)))
                    (list dependencies)
                    dependencies))
         (slot-specs (cond ((null slots) '())
                           ((and (= 1 (length slots)) (null (first slots))) '())
                           ((and (= 1 (length slots))
                                 (consp (first slots))
                                 (consp (first (first slots))))
                            (first slots))
                           (t slots))))
    `(progn
       (defclass ,name (service)
         ,slot-specs
         (:default-initargs :name ,(intern (symbol-name name) :keyword)
                            :dependencies ',names)
         (:documentation
          ,(or documentation
               (format nil "Native service ~a (dependencies: ~a)."
                       name (if names
                                (format nil "~{~a~^, ~}" names)
                                "none")))))
       (defun ,constructor (&rest initargs)
         ,(format nil "Construct a ~a from INITARGS." name)
         (apply #'make-instance ',name initargs))
       ',name)))
