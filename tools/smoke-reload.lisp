;;;; smoke-reload.lisp --- RELOAD-SERVICE on a live standard tree, with assertions
;;;;
;;;;   HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
;;;;
;;;; Boots the standard driver (no LLM call), creates an agent and a session
;;;; event, reloads the session store through EIKONAL.HARNESS.NATIVE.HOST:CONTEXT-RELOAD
;;;; (the host's RELOAD-SERVICE path), and checks that the store, the session,
;;;; and the agent's link to it all survive.  This is the reproducible evidence
;;;; for P6's "live session reload does not lose the conversation" exit.

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))

(asdf:load-system "eikonal.harness.boot.standard-driver")
(asdf:load-system "eikonal.harness.boot.turn")

(defun scratch-dir (label)
  (let ((path (format nil "~a/~a-~6,'0x"
                      (string-right-trim
                       "/" (namestring (uiop:temporary-directory)))
                      label (random 1000000))))
    (ensure-directories-exist (uiop:ensure-directory-pathname path))
    path))

(defun smoke-reload ()
  (let* ((workspace (scratch-dir "dsh-reload-ws"))
         (home (scratch-dir "dsh-reload-home"))
         (driver (eikonal.harness.boot.standard-driver:start
                  (list :workspace workspace :home home
                        :permission-mode :workspace-write)))
         (ctx (getf driver :ctx))
         (store (eikonal.harness.native.host:context-get
                 ctx eikonal.harness.native.session:+sessions-service-name+)))
    (unless (null (getf driver :inactive))
      (error "tree has inactive rows: ~s" (getf driver :inactive)))
    (unless (typep store 'eikonal.harness.native.session:session-store)
      (error "the :sessions key is not a session store: ~s" store))
    (unwind-protect
         (multiple-value-bind (agent id dispose)
             (eikonal.harness.boot.turn:create-agent
              ctx (getf driver :config) workspace)
           (declare (ignore id))
           (unwind-protect
                (let* ((session (eikonal.harness.native.agent:agent-session agent))
                       (before (length (eikonal.harness.native.session:session-events
                                        session))))
                  (eikonal.harness.native.session:session-append
                   session :test/note (list :value "survives reload"))
                  (let ((again (eikonal.harness.native.host:context-reload
                                ctx eikonal.harness.native.session:+sessions-service-name+)))
                    (unless (eq again store)
                      (error "reload changed the service identity"))
                    (unless (eikonal.harness.native.host:service-active-p again)
                      (error "reloaded service is not active"))
                    (unless (eq session
                                (eikonal.harness.native.agent:agent-session agent))
                      (error "the agent lost its session"))
                    (unless (= (1+ before)
                               (length (eikonal.harness.native.session:session-events
                                        session)))
                      (error "the session lost events across reload"))
                    (unless (find :test/note
                                  (eikonal.harness.native.session:session-events session)
                                  :key #'eikonal.harness.native.session:event-type
                                  :test #'equal)
                      (error "the appended event is no longer in the session"))
                    (format t "~&RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=~d events-after=~d~%"
                            before
                            (length (eikonal.harness.native.session:session-events
                                     session)))))
             (funcall dispose)))
      (eikonal.harness.boot.standard-driver:stop driver))))

(handler-case (progn (smoke-reload) (uiop:quit 0))
  (error (condition)
    (format *error-output* "~&RELOAD-SMOKE-FAILED: ~a~%" condition)
    (uiop:quit 1)))
