;;;; tree.lisp --- the tree assembles, and every service it mounts resolves
;;;;
;;;; One boot of the minimal tree over a scratch workspace, asserted through the
;;;; services the rows provide and through the loader audit: no row is inactive,
;;;; which is the claim the whole batch rests on.

(in-package #:eikonal.harness.boot.minimal-driver/tests)

(in-suite minimal-driver-suite)

(test boots-the-minimal-tree-and-resolves-every-service
  (let* ((workspace (make-scratch-dir))
         (driver (start (list :workspace workspace :port 0)))
         (ctx (getf driver :ctx)))
    (unwind-protect
         (progn
           (is (typep ctx 'cordis:context))
           ;; No row failed to activate and none is waiting on a service.
           (is (null (inactive-entries ctx)))
           ;; Every service the service rows provide is resolvable from the root,
           ;; which is what proves each row mounted rather than merely resolved.
           ;; The names are the providing packages' own symbols, because a
           ;; service is keyed by symbol identity.
           (dolist (name (list +agents-service-name+
                               +sessions-service-name+
                               +session-projections-service-name+
                               +sandbox-policy-service-name+
                               +subprocess-service-name+
                               +terminals-service-name+
                               'timer
                               +system-prompt-service-name+
                               +tool-runtime-service-name+
                               'llm
                               'deepseek-llm-api-extensions
                               +agent-loop-service-name+))
             (is (not (null (cordis:context-get ctx name)))))
           ;; The port was actually bound, not left at the requested 0.
           (is (and (integerp (getf driver :port)) (plusp (getf driver :port))))
           ;; The generated tree file exists while the driver runs.
           (is (uiop:file-exists-p (getf driver :tree-path))))
      (funcall (getf driver :stop)))
    ;; Stopping removes the tree file it wrote.
    (is (not (uiop:file-exists-p (getf driver :tree-path))))))

(test refuses-a-workspace-that-is-not-a-string
  (is (signalled-condition
       (lambda () (start (list :workspace 17 :port 0))))))
