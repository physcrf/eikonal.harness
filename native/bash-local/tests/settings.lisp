;;;; settings.lisp --- the `bash' settings section over the composition entry
;;;;
;;;; The source installed the section from a `ctx.inject([\"settings\"])' child
;;;; fiber and read it back through the generated config view.  Here the settings
;;;; provider is a constructor argument: the executor registers the section at
;;;; ACTIVATE on its registration context, reads the scope at each command, and
;;;; withdraws the namespace at DEACTIVATE.  The cases below therefore drive the
;;;; same user-visible behaviour — a committed section outranks the entry, a
;;;; refused value keeps the last good one, a detached provider falls back, and an
;;;; unloaded executor leaves no namespace behind — through the native seam.
;;;;
;;;; One upstream case is dropped: `refuses a grace period longer than a timer can
;;;; carry' checks the `MAX_TIMER_DELAY_MS' bound, which this port does not carry
;;;; (LOG.MD §4.4), so there is no counterpart.

(in-package #:eikonal.harness.native.bash-local/tests)

(in-suite bash-local-suite)

;;; ---------------------------------------------------------------------------
;;; Booting
;;; ---------------------------------------------------------------------------

;;; BOOT-SETTINGS and WITH-SETTINGS-DEPLOYMENT live in SUITE.LISP, because they
;;; construct the deployment every settings case runs over.

;;; ---------------------------------------------------------------------------
;;; The cases
;;; ---------------------------------------------------------------------------

(test resolves-the-user-layer-over-the-composition-entry
  (with-settings-deployment (ctx settings bash settings-fiber executor
                                 :config (config :timeout-ms 60000))
    (is (eql 60000 (getf (bash-local-executor-config bash) :timeout-ms)))
    (settings-update settings +shell-settings-namespace+ (list :timeout-ms 5000))
    (is (eql 5000 (getf (bash-local-executor-config bash) :timeout-ms)))))

(test refuses-a-stored-value-the-constructor-would-have-rejected
  (with-settings-deployment (ctx settings bash settings-fiber executor
                                 :config (config :timeout-ms 60000))
    (is (signalled-with "positive finite"
                        (lambda ()
                          (settings-update settings +shell-settings-namespace+
                                           (list :timeout-ms 0)))))
    (is (eql 60000 (getf (bash-local-executor-config bash) :timeout-ms)))))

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
    (is (eql 5000 (getf (bash-local-executor-config bash) :timeout-ms)))
    (cordis:fiber-dispose settings-fiber)
    (is (eql 60000 (getf (bash-local-executor-config bash) :timeout-ms)))))

(test keeps-the-composition-entry-when-no-settings-provider-is-mounted
  (with-settings-deployment (ctx settings bash settings-fiber executor
                                 :with-settings nil
                                 :config (config :timeout-ms 1234))
    (is (eql 1234 (getf (bash-local-executor-config bash) :timeout-ms)))))

(test releases-the-namespace-when-the-executor-unloads
  (with-settings-deployment (ctx settings bash settings-fiber executor)
    (is (member +shell-settings-namespace+
                (map 'list #'settings-descriptor-ns (settings-describe settings))
                :test #'equal))
    (cordis:fiber-dispose executor)
    (is (not (member +shell-settings-namespace+
                     (map 'list #'settings-descriptor-ns (settings-describe settings))
                     :test #'equal)))))
