;;;; removal.lisp --- whether a bundle may be removed now

(in-package #:eikonal.harness.boot.plugin-manager/tests)

(in-suite plugin-manager-suite)

(defun removal-facts (&key (bundle (list :name "web-app" :removable t :enabled t))
                           (hmr-p t) (started-p nil)
                           (contributions '((:id "preset-standard" :name "agent-preset")))
                           (entries nil))
  (list :bundle bundle :hmr-p hmr-p :started-p started-p
        :contributions contributions :entries entries))

(test an-absent-or-unmanaged-bundle-is-not-removable
  (is (eq :not-removable (removal-refusal (removal-facts :bundle nil))))
  (is (eq :not-removable (removal-refusal (removal-facts
                                           :bundle (list :name "web-app" :removable nil))))))

(test a-running-bundle-without-hot-reload-needs-a-restart
  ;; Started before this process, and no HMR: the plugins would keep running.
  (is (eq :stop-profile (removal-refusal (removal-facts :hmr-p nil :started-p t))))
  ;; A live contributed row is the same signal when the bundle was not started.
  (is (eq :stop-profile (removal-refusal
                         (removal-facts :hmr-p nil :started-p nil
                                        :entries '((:id "preset-standard" :name "agent-preset"
                                                    :live-p t)))))))

(test a-live-row-holds-the-package-open
  (is (eq :bundle-in-use (removal-refusal
                          (removal-facts :entries '((:id "preset-standard" :name "agent-preset"
                                                     :live-p t))))))
  ;; A live row of another bundle does not.
  (is (null (removal-refusal
             (removal-facts :entries '((:id "other-row" :name "other" :live-p t)))))))

(test an-idle-bundle-with-hot-reload-may-be-removed
  (is (null (removal-refusal (removal-facts :entries '((:id "preset-standard"
                                                         :name "agent-preset"
                                                         :live-p nil)))))))
