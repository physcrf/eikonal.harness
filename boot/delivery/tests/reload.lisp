;;;; reload.lisp --- RELOAD-SERVICE on a live tree, and the state it must keep
;;;;
;;;; I5 of docs/native-architecture.md says state migration is explicit and reload
;;;; has a test.  The first case replaces a service's ACTIVATE definition after it
;;;; is mounted and checks that RELOAD-SERVICE ran the new definition while
;;;; MIGRATE-STATE carried the live counter across it.  The second boots the real
;;;; standard tree, creates an agent and a session event, and reloads the session
;;;; store: the store, the session object, and the agent's link to it must all
;;;; survive, because that is P6's exit criterion ("live session reload does not
;;;; lose the conversation").

(in-package #:eikonal.harness.boot.delivery/tests)

(in-suite delivery-suite)

;;; ---------------------------------------------------------------------------
;;; A service whose definition is replaced while it is mounted
;;; ---------------------------------------------------------------------------

(eikonal.harness.native.host:define-service reload-probe ()
  ((version :initform :v1 :accessor reload-probe-version)
   (state :initform 0 :accessor reload-probe-state)))

(defmethod eikonal.harness.native.host:activate ((service reload-probe))
  (setf (reload-probe-version service) :v1))

(defmethod eikonal.harness.native.host:deactivate ((service reload-probe))
  (declare (ignore service))
  (values))

(defmethod eikonal.harness.native.host:migrate-state ((service reload-probe))
  (incf (reload-probe-state service)))

(test reload-runs-a-replaced-definition-and-migrates-state
  (let ((ctx (eikonal.harness.native.host:make-host-context :name "reload-probe-test"))
        (service (make-reload-probe)))
    (unwind-protect
         (progn
           (eikonal.harness.native.host:context-mount-services ctx (list service))
           (is (eq :v1 (reload-probe-version service)))
           ;; The definition a running system picks up is the one compiled now,
           ;; not the one that was current when the service mounted.
           (eval '(defmethod eikonal.harness.native.host:activate
                        ((service reload-probe))
                    (setf (reload-probe-version service) :v2)))
           (let ((again (eikonal.harness.native.host:context-reload ctx :reload-probe)))
             (is (eq service again))
             (is (eq :v2 (reload-probe-version service)))
             (is (= 1 (reload-probe-state service)))
             (is (eikonal.harness.native.host:service-active-p service)))
           ;; The protocol generic itself is the surface a host or a REPL calls;
           ;; CONTEXT-RELOAD adds the active check and the fiber failure record.
           (is (eq service (eikonal.harness.native.host:reload-service service)))
           (is (= 2 (reload-probe-state service))))
      (eikonal.harness.native.host:dispose-context ctx))))

;;; ---------------------------------------------------------------------------
;;; The live standard tree
;;; ---------------------------------------------------------------------------

(defun start-live-standard-tree ()
  "Boot the standard tree over scratch roots and answer (VALUES DRIVER WORKSPACE)."
  (let* ((workspace (make-scratch-dir "dsh-delivery-ws"))
         (home (make-scratch-dir "dsh-delivery-home"))
         (driver (eikonal.harness.boot.standard-driver:start
                  (list :workspace workspace
                        :home home
                        :permission-mode :workspace-write))))
    (values driver workspace)))

(test reloading-the-live-session-store-keeps-agent-and-session-state
  (multiple-value-bind (driver workspace) (start-live-standard-tree)
    (unwind-protect
         (let* ((ctx (getf driver :ctx))
                (store (eikonal.harness.native.host:context-get
                        ctx eikonal.harness.native.session:+sessions-service-name+)))
           (is (null (getf driver :inactive)))
           (is (typep store 'eikonal.harness.native.session:session-store))
           (multiple-value-bind (agent id dispose)
               (eikonal.harness.boot.turn:create-agent
                ctx (getf driver :config) workspace)
             (declare (ignore id))
             (unwind-protect
                  (let* ((session (eikonal.harness.native.agent:agent-session agent))
                         (before (length (eikonal.harness.native.session:session-events
                                          session))))
                    ;; A real event the conversation would have carried.
                    (eikonal.harness.native.session:session-append
                     session :test/note (list :value "survives reload"))
                    (is (= (1+ before)
                           (length (eikonal.harness.native.session:session-events
                                    session))))
                    ;; The host is the live tree; RELOAD-SERVICE runs through
                    ;; the protocol the host re-exports, in place.
                    (let ((again
                            (eikonal.harness.native.host:context-reload
                             ctx eikonal.harness.native.session:+sessions-service-name+)))
                      (is (eq again store))
                      (is (eikonal.harness.native.host:service-active-p again))
                      (is (eq store
                              (eikonal.harness.native.host:context-get
                               ctx eikonal.harness.native.session:+sessions-service-name+)))
                      ;; The agent still points at the same live session, and the
                      ;; conversation still holds the event appended before reload.
                      (is (eq session
                              (eikonal.harness.native.agent:agent-session agent)))
                      (is (= (1+ before)
                             (length (eikonal.harness.native.session:session-events
                                      session))))
                      (is (find :test/note
                                (eikonal.harness.native.session:session-events session)
                                :key #'eikonal.harness.native.session:event-type
                                :test #'equal))))
               (funcall dispose))))
      (eikonal.harness.boot.standard-driver:stop driver))))
