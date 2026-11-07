;;;; settings.lisp --- the `bash' settings section over the composition entry
;;;;
;;;; One upstream case is dropped: `refuses a grace period longer than a timer can
;;;; carry' checks the `MAX_TIMER_DELAY_MS' bound, which this port does not carry
;;;; (LOG.MD §4.4), so there is no counterpart.

(in-package #:eikonal.harness.shell.bash-local/tests)

(in-suite bash-local-suite)

;;; ---------------------------------------------------------------------------
;;; The smallest real provider: one in-memory document, always writable
;;; ---------------------------------------------------------------------------

(cordis:defservice bash-memory-settings (settings)
    ()
  :documentation
  "In-memory settings provider whose document is the plugin's `:doc' config.

The base class's document cache IS the storage: LOAD reads the configured document
into it and PERSIST is a no-op, so there is one place a section can be.")

(defmethod settings-provider-writable-p ((provider bash-memory-settings))
  (declare (ignore provider))
  t)

(defmethod settings-provider-load ((provider bash-memory-settings))
  "The configured document."
  (getf (cordis:service-config provider) :doc))

(defmethod settings-provider-persist ((provider bash-memory-settings) ns section)
  (declare (ignore provider ns section))
  (values))

;;; ---------------------------------------------------------------------------
;;; Booting
;;; ---------------------------------------------------------------------------

(defun boot-settings (&key (with-settings t) (config (config)))
  "Mount the provider (optionally), then the executor.

Answers (VALUES CTX SETTINGS BASH SETTINGS-FIBER EXECUTOR-FIBER)."
  (let* ((ctx (cordis:make-context)))
    (plug ctx 'eikonal.harness.subprocess.subprocess-local:local-subprocess-runtime)
    (let* ((settings-fiber (when with-settings
                             (plug ctx 'bash-memory-settings (list :doc '()))))
           (executor (plug ctx 'local-bash-executor config)))
      (values ctx
              (cordis:context-get ctx 'settings)
              (shell-of ctx)
              settings-fiber
              executor))))

(defmacro with-settings-deployment ((ctx settings bash settings-fiber executor
                                     &key (with-settings t) (config nil)) &body body)
  `(multiple-value-bind (,ctx ,settings ,bash ,settings-fiber ,executor)
       (boot-settings :with-settings ,with-settings :config (or ,config (config)))
     (declare (ignorable ,ctx ,settings ,bash ,settings-fiber ,executor))
     (unwind-protect (progn ,@body)
       (ignore-errors (cordis:fiber-dispose (cordis:context-fiber ,ctx))))))

;;; ---------------------------------------------------------------------------
;;; The cases
;;; ---------------------------------------------------------------------------

(test resolves-the-user-layer-over-the-composition-entry
  (with-settings-deployment (ctx settings bash settings-fiber executor
                                 :config (config :timeout-ms 60000))
    (is (eql 60000 (bash-local-config-timeout-ms (bash-local-executor-config bash))))
    (settings-update settings +shell-settings-namespace+ (list :timeout-ms 5000))
    (is (eql 5000 (bash-local-config-timeout-ms (bash-local-executor-config bash))))))

(test refuses-a-stored-value-the-constructor-would-have-rejected
  (with-settings-deployment (ctx settings bash settings-fiber executor
                                 :config (config :timeout-ms 60000))
    (is (signalled-with "positive finite"
                        (lambda ()
                          (settings-update settings +shell-settings-namespace+
                                           (list :timeout-ms 0)))))
    (is (eql 60000 (bash-local-config-timeout-ms (bash-local-executor-config bash))))))

(test serves-the-stored-section-to-every-later-read
  (with-settings-deployment (ctx settings bash settings-fiber executor)
    (settings-update settings +shell-settings-namespace+
                     (list :max-output-bytes 1024 :cwd "/tmp"))
    (let ((spec (shell-resolve bash (list :command "true"))))
      (is (eql 1024 (shell-exec-spec-stdout-max-bytes spec)))
      (is (equal "/tmp" (shell-exec-spec-workdir spec))))))

(test falls-back-to-the-composition-entry-when-the-settings-provider-detaches
  (with-settings-deployment (ctx settings bash settings-fiber executor
                                 :config (config :timeout-ms 60000))
    (settings-update settings +shell-settings-namespace+ (list :timeout-ms 5000))
    (is (eql 5000 (bash-local-config-timeout-ms (bash-local-executor-config bash))))
    (cordis:fiber-dispose settings-fiber)
    (is (eql 60000 (bash-local-config-timeout-ms (bash-local-executor-config bash))))))

(test keeps-the-composition-entry-when-no-settings-provider-is-mounted
  (with-settings-deployment (ctx settings bash settings-fiber executor
                                 :with-settings nil
                                 :config (config :timeout-ms 1234))
    (is (eql 1234 (bash-local-config-timeout-ms (bash-local-executor-config bash))))))

(test releases-the-namespace-when-the-executor-unloads
  (with-settings-deployment (ctx settings bash settings-fiber executor)
    (is (member +shell-settings-namespace+
                (map 'list #'settings-descriptor-ns (settings-describe settings))
                :test #'equal))
    (cordis:fiber-dispose executor)
    (is (not (member +shell-settings-namespace+
                     (map 'list #'settings-descriptor-ns (settings-describe settings))
                     :test #'equal)))))
