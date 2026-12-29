;;;; suite.lisp --- the minimal profile's composition and lifetime
;;;;
;;;; RH3.1: the profile mounts an object graph.  Each tree row is a deployment
;;;; manifest (id, configuration) plus the constructor the
;;;; loader calls; the functions in BOOT/MINIMAL/SRC/TREE.LISP construct the
;;;; services under the public names consumers resolve.  These cases pin that
;;;; shape and the service table it produces.

(in-package #:eikonal.harness.boot.minimal/tests)

(def-suite minimal-suite
  :description "The minimal profile: object graph, service table, and teardown.")

(in-suite minimal-suite)

(defvar *scratch-dirs* '())

(defun make-scratch-dir ()
  (loop with base = (string-right-trim
                     "/" (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/dsh-minimal-tests-~6,'0x" base (random 1000000))
        do (ensure-directories-exist (uiop:ensure-directory-pathname path))
           (push path *scratch-dirs*)
           (return path)))

(defun cleanup-scratch ()
  (let ((failures 0))
    (dolist (directory *scratch-dirs*)
      (handler-case
          (uiop:delete-directory-tree (uiop:ensure-directory-pathname directory)
                                      :validate t :if-does-not-exist :ignore)
        (error () (incf failures))))
    (setf *scratch-dirs* '())
    failures))

(defun test-config ()
  (let ((root (make-scratch-dir)))
    (ensure-directories-exist (merge-pathnames "skills/" root))
    (resolve-config (list :workspace root :home root))))

(defun public-service-names ()
  "The keys a consumer of the minimal profile resolves."
  (list eikonal.harness.native.agent:+agents-service-name+
        eikonal.harness.native.session:+sessions-service-name+
        eikonal.harness.native.tools:+tool-runtime-service-name+
        eikonal.harness.native.system-prompt:+system-prompt-service-name+
        eikonal.harness.native.sandbox-policy:+sandbox-policy-service-name+
        eikonal.harness.native.session-projection:+session-projections-service-name+
        eikonal.harness.native.subprocess:+subprocess-service-name+
        eikonal.harness.native.terminal:+terminals-service-name+
        eikonal.harness.native.timer:+timer-service-name+
        eikonal.harness.native.agent-loop:+agent-loop-service-name+
        'eikonal.harness.native.llm:llm
        'eikonal.harness.native.deepseek-llm-api-extensions:deepseek-llm-api-extensions))

(test boots-the-object-graph-with-no-inactive-row
  (let ((config (test-config)))
    (multiple-value-bind (host path) (boot-tree config)
      (unwind-protect
           (progn
             (is (null path) "RH3.1: no generated tree file")
             (is (null (eikonal.harness.native.host:inactive-entries host))))
        (dispose-tree host path)))))

(test registers-every-public-service-name
  (let ((config (test-config)))
    (multiple-value-bind (host path) (boot-tree config)
      (unwind-protect
           (dolist (name (public-service-names))
             (is (not (null (eikonal.harness.native.host:context-service
                             host name :errorp nil)))
                 (format nil "no service registered as ~s" name))
             (is (eikonal.harness.native.service:service-active-p
                  (eikonal.harness.native.host:context-service host name))))
        (dispose-tree host path)))))

(test every-row-carries-a-constructor-and-no-provide-map
  ;; The manifest may still say `:provide nil' for a private service, but it no
  ;; longer maps a native key onto a consumer key: the constructor states the
  ;; public name, so the loader's default publish is the right one.
  (dolist (row (tree-rows (test-config)))
    (let* ((config (getf row :config))
           (services (getf config :services))
           (provide (getf config :provide)))
      (is (vectorp services))
      (is (plusp (length services)))
      (is (every (lambda (item)
                   (or (functionp item)
                       (and (symbolp item) (not (keywordp item))
                            (fboundp item))
                       (eikonal.harness.native.service:service-p item)))
                 services)
          (format nil "row ~a does not carry a constructor: ~s"
                  (getf row :id) services))
      (is (or (null provide) (not (consp provide)))
          (format nil "row ~a still carries a provide map: ~s"
                  (getf row :id) provide)))))

(test the-manifest-keeps-the-minimal-row-set
  (let* ((rows (tree-rows (test-config)))
         (ids (mapcar (lambda (row) (getf row :id)) rows)))
    (is (= 17 (length ids)))
    (dolist (id '("agent-registry" "session-store" "session-projection"
                  "llm-retry" "sandbox-policy" "subprocess-local" "terminal"
                  "terminal-bash" "timer" "system-prompt" "tool-runtime"
                  "tool-executor-native" "persistent-bash" "llm-runtime"
                  "deepseek-llm-api-extensions" "llm-deepseek" "agent-loop"))
      (is (member id ids :test #'string=)
          (format nil "missing row ~a" id)))))

(test dependencies-come-from-service-metadata-not-row-injects
  (dolist (row (tree-rows (test-config)))
    (is (null (getf row :inject))
        (format nil "row ~a still declares :inject" (getf row :id))))
  (let ((config (test-config)))
    (multiple-value-bind (host path) (boot-tree config)
      (unwind-protect
           (let ((registry (eikonal.harness.native.host:context-service
                            host eikonal.harness.native.agent:+agents-service-name+)))
             (is (member
                  eikonal.harness.native.session-projection:+session-projections-service-name+
                  (eikonal.harness.native.service:service-dependencies registry)))
             (is (eikonal.harness.native.service:service-active-p
                  (eikonal.harness.native.host:context-service
                   host eikonal.harness.native.session-projection:+session-projections-service-name+))))
        (dispose-tree host path)))))

(test the-deployment-manifest-round-trips-and-mounts
  ;; The rows stay printable: the constructor is named, so WRITE-TREE-FILE can
  ;; still produce the diffable manifest and READ-TREE-FILE can mount it back.
  (let* ((config (test-config))
         (path (write-tree-file config))
         (rows (read-tree-file path)))
    (unwind-protect
         (let ((host (eikonal.harness.native.host:make-host-context
                      :name "minimal-manifest")))
           (unwind-protect
                (progn
                  (eikonal.harness.native.host:mount-tree host rows)
                  (is (null (eikonal.harness.native.host:inactive-entries host)))
                  (dolist (name (public-service-names))
                    (is (not (null (eikonal.harness.native.host:context-service
                                    host name :errorp nil))))))
             (eikonal.harness.native.host:dispose-context host)))
      (ignore-errors (delete-file path)))))

(test reload-keeps-the-object-on-the-graph
  ;; RH3.1: reload is a lifecycle call on the same object, not a row re-mount.
  (let ((config (test-config)))
    (multiple-value-bind (host path) (boot-tree config)
      (unwind-protect
           (let* ((name eikonal.harness.native.session:+sessions-service-name+)
                  (store (eikonal.harness.native.host:context-service host name))
                  (again (eikonal.harness.native.host:context-reload host name)))
             (is (eq store again) "reload replaced the service object")
             (is (eikonal.harness.native.service:service-active-p again))
             ;; Every other public name still resolves after the reload.
             (dolist (public (public-service-names))
               (is (not (null (eikonal.harness.native.host:context-service
                               host public :errorp nil))))))
        (dispose-tree host path)))))

(test config-validation-comes-from-defconfig
  (signals eikonal.harness.native.config:config-type-error
    (resolve-config (list :workspace "")))
  (signals eikonal.harness.native.config:config-type-error
    (resolve-config (list :port -1)))
  (is (not (listp (resolve-config (list :workspace "/tmp"))))))

(test log-options-are-validated-and-the-sink-is-wired
  (signals eikonal.harness.native.config:config-type-error
    (resolve-config (list :workspace "/tmp" :home "/tmp"
                          :config-overrides (list :log-sink 42))))
  (signals eikonal.harness.native.config:config-type-error
    (resolve-config (list :workspace "/tmp" :home "/tmp"
                          :config-overrides (list :log-threshold 99))))
  (signals eikonal.harness.native.config:config-type-error
    (resolve-config (list :workspace "/tmp" :home "/tmp"
                          :config-overrides (list :log-buffer-size 0))))
  (signals eikonal.harness.native.config:config-type-error
    (resolve-config (list :workspace "/tmp" :home "/tmp"
                          :config-overrides (list :metrics-sink 42))))
  (let ((messages '())
        (root (make-scratch-dir)))
    (ensure-directories-exist (merge-pathnames "skills/" root))
    (let ((config
            (resolve-config
             (list :workspace root :home root
                   :config-overrides
                   (list :log-sink (lambda (message) (push message messages))
                         :log-threshold
                         eikonal.harness.native.host:+log-warn+)))))
      (multiple-value-bind (host path) (boot-tree config)
        (unwind-protect
             (let ((logger (eikonal.harness.native.host:context-logger host)))
               (eikonal.harness.native.host:logger-info logger "info dropped")
               (eikonal.harness.native.host:logger-warn
                logger "token ~a" "sk-live-0123456789abcdef")
               (let ((texts (mapcar #'eikonal.harness.native.host:message-text
                                    messages)))
                 (is (not (member "info dropped" texts :test #'string=)))
                 (is (not (null (find "token [REDACTED]" texts
                                      :test #'string=))))))
          (dispose-tree host path))))))

(test the-metrics-sink-receives-derived-session-records
  (let* ((records '())
         (root (make-scratch-dir)))
    (ensure-directories-exist (merge-pathnames "skills/" root))
    (let ((config
            (resolve-config
             (list :workspace root :home root
                   :config-overrides
                   (list :metrics-sink (lambda (record) (push record records)))))))
      (multiple-value-bind (host path) (boot-tree config)
        (unwind-protect
             (let ((session
                     (eikonal.harness.native.session:session-create
                      "minimal-metrics")))
               (eikonal.harness.native.host:context-emit
                host 'session/event session
                (list :type :turn/start :seq 1 :time 100 :data (list :turn 1)))
               (eikonal.harness.native.host:context-emit
                host 'session/event session
                (list :type :turn/end :seq 2 :time 160
                      :data (list :turn 1 :reason (list :kind :completed))))
               (is (= 1 (length records)))
               (is (= 60 (getf (first records) :duration-ms))))
          (dispose-tree host path))))))

(define-test-runner run-tests minimal-suite "Harness minimal profile"
  :cleanup #'cleanup-scratch)
