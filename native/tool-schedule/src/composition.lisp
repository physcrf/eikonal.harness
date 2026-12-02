;;;; composition.lisp --- the Schedule tools over a live host runtime
;;;;
;;;; One entry point a deployment calls: open the task store, install the
;;;; delivery runtime, register the four tools, and add the shared authorization
;;;; section.  Keeping the wiring here means a composition does not have to know
;;;; which store or runtime implementation is behind it.
;;;;
;;;; The wiring is stated as two native services rather than a function that
;;;; reaches into a context: SCHEDULE-TOOLS-SERVICE owns the four registrations
;;;; and the guidance section, and SCHEDULE-COMPOSITION-SERVICE couples it with a
;;;; SCHEDULE-RUNTIME-SERVICE so one ACTIVATE installs delivery and the tools and
;;;; one DEACTIVATE stops them in reverse.  REGISTER-SCHEDULE-COMPOSITION is the
;;;; convenience constructor a deployment (or a test) calls.

(in-package #:eikonal.harness.native.tool-schedule)

;;; ---------------------------------------------------------------------------
;;; The tools and their guidance
;;; ---------------------------------------------------------------------------

(define-service schedule-tools-service
    (:documentation
     "The four host-task Schedule tools and the `tool:schedule' guidance.

CONTEXT is the registration context the tool registry files the registrations
under; STORE is the task store the closures read; TOOL-RUNTIME is the tool
registry instance; SYSTEM-PROMPT is the optional prompt registry.  ACTIVATE
registers the tools and the section and keeps every disposer; DEACTIVATE
withdraws them in reverse.")
  ((context :initarg :context :reader schedule-tools-service-context)
   (store :initarg :store :reader schedule-tools-service-store)
   (tool-runtime :initarg :tool-runtime :reader schedule-tools-service-tool-runtime)
   (system-prompt :initarg :system-prompt :initform nil
                  :reader schedule-tools-service-system-prompt)
   (disposers :initform '() :accessor schedule-tools-service-disposers)))

(defmethod activate ((service schedule-tools-service))
  "Register the four tools and the guidance, keeping every disposer."
  (let ((disposers
          (register-host-schedule-tools (schedule-tools-service-context service)
                                        (schedule-tools-service-tool-runtime service)
                                        (schedule-tools-service-store service))))
    (let ((guidance (register-schedule-guidance
                     (schedule-tools-service-context service)
                     (schedule-tools-service-system-prompt service))))
      (when guidance
        (setf disposers (append disposers (list guidance)))))
    (setf (schedule-tools-service-disposers service) disposers)
    service))

(defmethod deactivate ((service schedule-tools-service))
  "Withdraw the guidance and the tool registrations in reverse order."
  (dolist (dispose (reverse (schedule-tools-service-disposers service)))
    (funcall dispose))
  (setf (schedule-tools-service-disposers service) '())
  (values))

;;; ---------------------------------------------------------------------------
;;; The composition
;;; ---------------------------------------------------------------------------

(define-service schedule-composition-service
    (:documentation
     "A host Schedule deployment: the delivery runtime plus the four tools.

CONTEXT is the registration context, SESSIONS is the Session store the runtime
resolves targets through, TOOL-RUNTIME is the tool registry, and SYSTEM-PROMPT is
the optional prompt registry.  STORE, or a file store under DIRECTORY, holds the
tasks; INTERVAL-MS is the background loop's sleep.

ACTIVATE constructs and starts the runtime service and the tools service, keeping
the disposers that stop them in reverse; START-ON-ACTIVATE NIL mounts the
deployment without spawning the loop, for a caller that drives TICK itself.")
  ((context :initarg :context :reader schedule-composition-service-context)
   (store :initarg :store :initform nil :accessor schedule-composition-service-store)
   (directory :initarg :directory :initform nil
              :reader schedule-composition-service-directory)
   (interval-ms :initarg :interval-ms :initform 1000
                :reader schedule-composition-service-interval-ms)
   (sessions :initarg :sessions :reader schedule-composition-service-sessions)
   (tool-runtime :initarg :tool-runtime
                 :reader schedule-composition-service-tool-runtime)
   (system-prompt :initarg :system-prompt :initform nil
                  :reader schedule-composition-service-system-prompt)
   (start-on-activate :initarg :start-on-activate :initform t
                      :reader schedule-composition-service-start-on-activate)
   (runtime-service :initform nil
                    :accessor schedule-composition-service-runtime-service)
   (tools-service :initform nil
                  :accessor schedule-composition-service-tools-service)
   (disposers :initform '() :accessor schedule-composition-service-disposers)))

(defmethod activate ((service schedule-composition-service))
  "Construct and start the runtime service, then install the tools over its store."
  (let* ((context (schedule-composition-service-context service))
         (runtime (make-schedule-runtime-service
                   :context context
                   :store (schedule-composition-service-store service)
                   :directory (schedule-composition-service-directory service)
                   :sessions (schedule-composition-service-sessions service)
                   :interval-ms (schedule-composition-service-interval-ms service))))
    (activate runtime)
    (setf (schedule-composition-service-runtime-service service) runtime
          ;; The store is the runtime's when the constructor stated none: the
          ;; runtime opened the directory's file store or a fresh memory store,
          ;; and the tools must register over the same one.
          (schedule-composition-service-store service)
          (schedule-runtime-service-store runtime))
    (handler-case
        (let ((tools (make-schedule-tools-service
                      :context context
                      :store (schedule-runtime-service-store runtime)
                      :tool-runtime (schedule-composition-service-tool-runtime service)
                      :system-prompt (schedule-composition-service-system-prompt service))))
          (activate tools)
          (setf (schedule-composition-service-tools-service service) tools
                (schedule-composition-service-disposers service)
                (list (lambda () (deactivate tools))
                      (lambda () (deactivate runtime))))
          (when (schedule-composition-service-start-on-activate service)
            (schedule-runtime-service-start runtime))
          service)
      (error (condition)
        ;; A failed tool installation is a failed activation: stop the loop this
        ;; activation started before the context rolls the service back.
        (deactivate runtime)
        (setf (schedule-composition-service-runtime-service service) nil)
        (error condition)))))

(defmethod deactivate ((service schedule-composition-service))
  "Stop the runtime and withdraw the tools, in reverse activation order."
  (dolist (dispose (reverse (schedule-composition-service-disposers service)))
    (funcall dispose))
  (setf (schedule-composition-service-disposers service) '()
        (schedule-composition-service-tools-service service) nil
        (schedule-composition-service-runtime-service service) nil)
  (values))

(defun register-schedule-composition (context &key store directory (interval-ms 1000)
                                                  (start t) sessions tool-runtime
                                                  system-prompt)
  "Install the Schedule runtime and tools on CONTEXT.

STORE, or a file store under DIRECTORY, holds the tasks; SESSIONS is the Session
store and TOOL-RUNTIME the tool registry the composition supplies, and
SYSTEM-PROMPT is the optional prompt registry.  The runtime is started unless
START is NIL.  Answers `(VALUES RUNTIME STORE)' so a test or a caller can stop the
runtime or read the tasks."
  (let ((service (make-schedule-composition-service
                  :context context
                  :store store
                  :directory directory
                  :interval-ms interval-ms
                  :sessions sessions
                  :tool-runtime tool-runtime
                  :system-prompt system-prompt
                  :start-on-activate start)))
    (activate service)
    (values (schedule-runtime-service-runtime
             (schedule-composition-service-runtime-service service))
            (schedule-composition-service-store service))))
