;;;; suite.lisp --- the suite, its fixtures, and its entry point

(in-package #:eikonal.harness.boot.standard-driver/tests)

(def-suite standard-driver-suite
  :description "The standard profile's two faces and the tree they mount.")

(in-suite standard-driver-suite)

;;; ---------------------------------------------------------------------------
;;; Scratch directories
;;; ---------------------------------------------------------------------------

(defvar *scratch-dirs* '()
  "Scratch directories this run created.  RUN-TESTS removes them again.")

(defvar *counter* 0
  "Makes every scratch name this run mints distinct.")

(defun strip-slashes (path)
  "PATH without trailing slashes, except that the root keeps its one slash."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/)) do (decf end))
    (subseq path 0 end)))

(defun make-scratch-dir (&optional (label "dsh-standard-driver"))
  "Create a fresh directory under the temporary directory and answer its path."
  (loop with base = (strip-slashes (namestring (uiop:temporary-directory)))
        for path = (format nil "~a/~a-~6,'0x" base label (incf *counter*))
        when (handler-case (progn (ensure-directories-exist
                                   (uiop:ensure-directory-pathname path))
                                  t)
               (error () nil))
          do (setf *scratch-dirs* (append *scratch-dirs* (list path)))
             (return path)))

(defun remove-tree (path)
  "Remove PATH and everything below it."
  (let ((stats (handler-case (sb-posix:lstat path)
                 (sb-posix:syscall-error () nil))))
    (when stats
      (let ((mode (sb-posix:stat-mode stats)))
        (cond ((sb-posix:s-islnk mode) (sb-posix:unlink path))
              ((sb-posix:s-isdir mode)
               (let ((base (uiop:ensure-directory-pathname path)))
                 (dolist (entry (append (uiop:directory-files base)
                                        (uiop:subdirectories base)))
                   (remove-tree (strip-slashes (namestring entry)))))
               (sb-posix:chmod path #o700)
               (sb-posix:rmdir path))
              (t (sb-posix:unlink path))))))
  (values))

;;; ---------------------------------------------------------------------------
;;; The configuration a test mounts
;;; ---------------------------------------------------------------------------

(defun test-config (&key (mode :workspace-write))
  "A resolved configuration over fresh scratch directories."
  (let ((workspace (make-scratch-dir "dsh-standard-ws"))
        (home (make-scratch-dir "dsh-standard-home")))
    (list :workspace workspace
          :home home
          :permission-mode mode
          :provider "deepseek-official"
          :model "deepseek-flash"
          :api-key-env "DEEPSEEK_API_KEY"
          :base-url nil)))

;;; ---------------------------------------------------------------------------
;;; Entry point
;;; ---------------------------------------------------------------------------

(test config-validation-comes-from-defconfig
  (signals eikonal.harness.native.config:config-type-error
    (resolve-config (list :workspace "" :home "/tmp")))
  (signals eikonal.harness.native.config:config-type-error
    (resolve-config (list :workspace "/tmp" :home "/tmp"
                          :extra-roots (list "relative"))))
  (signals eikonal.harness.native.config:config-type-error
    (resolve-config (list :workspace "/tmp" :home "/tmp"
                          :extra-roots (vector "relative"))))
  (let ((config (resolve-config
                 (list :workspace "/tmp" :home "/tmp"
                       :extra-roots (vector "/one" "/two")))))
    (is (not (listp config)))
    (is (equalp #("/one" "/two")
                (eikonal.harness.native.config:config-option
                 config :extra-roots))))
  (let ((config
          (resolve-config
           (list :workspace "/tmp" :home "/tmp"
                 :config-overrides
                 (list :extra-rows (list (list :id "extra"))
                       :compaction-policy (list :threshold-ratio 0.5))))))
    (is (equal (list (list :id "extra"))
               (eikonal.harness.native.config:config-option
                config :extra-rows)))
    (is (equal (list :threshold-ratio 0.5)
               (eikonal.harness.native.config:config-option
                config :compaction-policy)))
    (is (equal "/tmp"
               (eikonal.harness.native.config:config-option
                config :workspace)))))

(test the-log-sink-is-configurable-and-redacted
  (let* ((messages '())
         (sink (lambda (message) (push message messages))))
    (let* ((config (append (test-config)
                           (list :config-overrides
                                 (list :log-sink sink
                                       :log-threshold
                                       eikonal.harness.native.host:+log-warn+))))
           (driver (start config)))
      (unwind-protect
           (let ((logger (eikonal.harness.native.host:context-logger
                          (getf driver :ctx))))
             (eikonal.harness.native.host:logger-info logger "info dropped")
             (eikonal.harness.native.host:logger-warn
              logger "token ~a" "sk-live-0123456789abcdef")
             (let ((texts (mapcar #'eikonal.harness.native.host:message-text
                                  messages)))
               (is (not (member "info dropped" texts :test #'string=)))
               (is (not (null (find "token [REDACTED]" texts
                                    :test #'string=))))))
        (funcall (getf driver :stop))))))

(test log-option-refusals-name-the-field
  (flet ((refuses (key value)
           (signals eikonal.harness.native.config:config-type-error
             (start (append (test-config)
                            (list :config-overrides (list key value)))))))
    (refuses :log-sink 42)
    (refuses :log-threshold 99)
    (refuses :log-buffer-size 0)
    (refuses :metrics-sink 42)))

(test the-metrics-sink-receives-derived-session-records
  (let* ((records '())
         (sink (lambda (record) (push record records)))
         (config (append (test-config)
                         (list :config-overrides (list :metrics-sink sink))))
         (driver (start config)))
    (unwind-protect
         (let* ((ctx (getf driver :ctx))
                (session
                  (eikonal.harness.native.session:session-create "driver-metrics")))
           (eikonal.harness.native.host:context-emit
            ctx 'session/event session
            (list :type :turn/start :seq 1 :time 100 :data (list :turn 1)))
           (eikonal.harness.native.host:context-emit
            ctx 'session/event session
            (list :type :turn/end :seq 2 :time 150
                  :data (list :turn 1 :reason (list :kind :completed))))
           (is (= 1 (length records)))
           (is (= 50 (getf (first records) :duration-ms)))
           (is (eq :completed (getf (first records) :reason-kind))))
      (funcall (getf driver :stop)))))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a non-interactive
SBCL run both report the failure through their exit status."
  (unwind-protect
       (let* ((results (run 'standard-driver-suite))
              (passed (results-status results)))
         (explain! results)
         (format t "~&~:[FAILED~;PASSED~]: Harness standard driver Common Lisp port~%"
                 passed)
         (unless passed
           (error "The harness standard driver test suite failed."))
         passed)
    (dolist (directory *scratch-dirs*)
      (ignore-errors (remove-tree directory)))
    (setf *scratch-dirs* '())))

(test default-recovery-policy-follows-the-debug-policy
  ;; RH2.1：dev/debug 默认 :interactive（restart 进 debugger），生产默认
  ;; :fail-fast（行为与不装策略一致）。
  (let ((eikonal.harness.util.debug-policy:*debug-policy* :debug))
    (is (typep (eikonal.harness.boot.standard-driver:default-recovery-policy)
               'eikonal.harness.native.tools:interactive-policy)))
  (let ((eikonal.harness.util.debug-policy:*debug-policy* :production))
    (is (typep (eikonal.harness.boot.standard-driver:default-recovery-policy)
               'eikonal.harness.native.tools:fail-fast-policy))))

(test the-local-attachment-store-answers-the-provider-image-seam
  ;; The provider and the store declare separate generics; the driver is the
  ;; bridge.  Without this method the provider's default signals for a working
  ;; local store (the 2026-12-11 image-in-history turn failure).
  (is (find-method #'eikonal.harness.native.llm-deepseek:attachment-store-read-image-request
                   nil
                   (list (find-class 'eikonal.harness.native.attachment-local:local-attachment-store)
                         (find-class 't)
                         (find-class 't))
                   nil)))
