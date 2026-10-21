;;;; boot.lisp --- mounting the root include and booting the tree

(in-package #:eikonal.harness.boot.app-boot/tests)

(in-suite app-boot-suite)

(defun boot-condition (file &rest arguments)
  "Boot FILE, returning the condition that stopped it rather than signalling it."
  (handler-case (progn (apply #'boot "test" file arguments) nil)
    (error (condition) condition)))

(test boot-mounts-the-configuration-and-returns-the-root-context
  (setf *started* '())
  (with-config-file (file "((:id \"ok\" :name \"app-boot-ok\" :config (:level 1)))")
    (let* ((ctx (boot "test" file))
           (loader (cordis:context-get ctx 'cordis-loader:loader)))
      (is (typep ctx 'cordis:context))
      ;; the row started with the configuration the file gave it
      (is (equal '(:level 1) (first *started*)))
      ;; the include is an entry of the tree beside the row it mounted
      (is (equal '("include" "include:ok")
                 (sort (loop for entry in (cordis-loader:entry-tree-entries loader)
                             collect (cordis-loader:entry-id entry))
                       #'string<)))
      ;; the harness home is resolvable from the root context, which is what a
      ;; configuration expression reaches it through
      (let ((provided (cordis:context-get ctx 'cordis-loader/config::eikonal.harness.home-path)))
        (is (not (null provided)))
        (is (stringp (if (functionp provided) (funcall provided) provided)))))))

(test boot-applies-the-patches-it-is-given
  (setf *started* '())
  (with-config-file (file "((:id \"ok\" :name \"app-boot-ok\" :config (:level 1)))")
    (boot "test" file :patches (list (list :id "ok" :config (list :level 2))))
    (is (equal '(:level 2) (first *started*)))))

(test an-unreadable-root-configuration-fails-the-boot
  ;; the include is app glue rather than a configuration row, so it is required
  ;; even though its id is on no list
  (let* ((missing (namestring (merge-pathnames "absent.lisp" *directory*)))
         (condition (boot-condition missing)))
    (is (typep condition 'startup-error))
    (is (search "include (required)" (boot-error-message condition)))
    (is (search "config file not found" (boot-error-message condition)))
    (is (equal missing (getf (startup-error-startup condition) :configuration-path)))
    (is (equal "include" (startup-entry-diagnostic-id
                          (first (startup-error-entries condition)))))
    (is (startup-entry-diagnostic-required
         (first (startup-error-entries condition))))))

(test an-inactive-entry-that-is-not-required-does-not-fail-the-boot
  (with-config-file (file "((:id \"bad\" :name \"app-boot-fail\"))")
    (let ((*error-output* (make-string-output-stream)))
      (is (typep (boot "test" file) 'cordis:context))
      (is (search "did not activate" (get-output-stream-string *error-output*))))))

(test an-inactive-required-entry-fails-the-boot
  (with-config-file (file "((:id \"agent-loop\" :name \"app-boot-fail\"))")
    (let ((condition (boot-condition file)))
      (is (typep condition 'startup-error))
      (is (search "agent-loop (required)" (boot-error-message condition)))
      (is (search "refused to start" (boot-error-message condition))))))

(test boot-keeps-the-startup-logs-a-failure-carries
  ;; a required entry whose plugin name does not resolve is logged as it fails, and
  ;; the collector outlives the root fiber's disposal so the boot can report it
  (with-config-file (file "((:id \"agent-loop\" :name \"app-boot-no-such-plugin\"))")
    (let ((*error-output* (make-string-output-stream)))
      (let* ((condition (boot-condition file))
             (messages (getf (startup-error-startup condition) :messages)))
        (is (typep condition 'startup-error))
        (is (plusp (length messages)))
        (is (some (lambda (record) (eq :error (getf record :type))) messages))))))

(test a-failing-host-preparation-is-labelled-as-such
  ;; PREPARE runs after the loader is installed and before any row mounts, so its
  ;; failure is reported as the host's rather than as the plugin tree's
  (with-config-file (file "((:id \"ok\" :name \"app-boot-ok\"))")
    (let ((condition (boot-condition file
                                     :prepare (lambda (ctx)
                                                (declare (ignore ctx))
                                                (error "no host")))))
      (is (typep condition 'boot-error))
      (is (not (typep condition 'startup-error)))
      (is (search "host preparation failed" (boot-error-message condition)))
      (is (search "no host" (boot-error-message condition))))))

(test a-configuration-that-cannot-be-parsed-fails-the-boot
  (with-config-file (file "((:id \"ok\"")
    (let ((condition (boot-condition file)))
      (is (typep condition 'startup-error))
      (is (search "include (required)" (boot-error-message condition))))))
