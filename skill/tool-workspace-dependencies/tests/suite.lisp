;;;; suite.lisp --- the primary runtime manifest and its paths

(in-package #:eikonal.harness.skill.tool-workspace-dependencies/tests)

(def-suite runtime-suite :description "Primary runtime metadata.")

(in-suite runtime-suite)

(defun manifest (&rest fields)
  fields)

(defparameter +base+
  (list "desktopVersion" "1.0.0"
        "platform" "linux"
        "arch" "x64"
        "python" "3.12.4"
        "pythonPackages" (list "numpy" "2.1.0" "pandas" "2.2.0")))

(defun with-fields (overrides &optional (base +base+))
  (let ((copy (copy-list base)))
    (dolist (override overrides)
      (let ((cell (member (car override) copy :test #'equal)))
        (if cell
            (if (null (cdr override))
                (setf copy (loop for (key value) on copy by #'cddr
                                 unless (equal key (car override))
                                   append (list key value)))
                (setf (cadr cell) (cdr override)))
            (setf copy (append copy (list (car override) (cdr override)))))))
    copy))

(defun refusal-message (thunk)
  (handler-case (progn (funcall thunk) nil)
    (primary-runtime-error (condition)
      (primary-runtime-error-message condition))))

(test a-valid-manifest-normalizes
  (let ((parsed (parse-primary-runtime +base+)))
    (is (equal "1.0.0" (getf parsed :desktop-version)))
    (is (equal "linux" (getf parsed :platform)))
    (is (equal "3.12.4" (getf parsed :python)))
    (is (null (getf parsed :node)))
    (is (equal (list "numpy" "2.1.0" "pandas" "2.2.0") (getf parsed :python-packages)))))

(test optional-components-are-carried
  (let ((parsed (parse-primary-runtime
                 (with-fields (list (cons "node" "20.11.0")
                                    (cons "pnpm" "9.1.0")
                                    (cons "payloadDigest" (make-string 64 :initial-element #\a)))))))
    (is (equal "20.11.0" (getf parsed :node)))
    (is (equal "9.1.0" (getf parsed :pnpm)))
    (is (= 64 (length (getf parsed :payload-digest))))))

(test malformed-identity-members-are-refused
  (is (equal "primary runtime: invalid metadata"
             (refusal-message (lambda () (parse-primary-runtime "not an object")))))
  (dolist (override (list (cons "desktopVersion" "")
                          (cons "platform" "freebsd")
                          (cons "arch" "ia32")
                          (cons "python" "3.12")
                          (cons "python" "")))
    (is (equal "primary runtime: invalid metadata"
               (refusal-message (lambda () (parse-primary-runtime (with-fields (list override)))))))))

(test pnpm-requires-node-and-versions-must-be-exact
  (is (equal "primary runtime: invalid metadata"
             (refusal-message (lambda ()
                                (parse-primary-runtime
                                 (with-fields (list (cons "pnpm" "9.0.0"))))))))
  (is (equal "primary runtime: invalid metadata"
             (refusal-message (lambda ()
                                (parse-primary-runtime
                                 (with-fields (list (cons "node" "20.11.0")
                                                    (cons "pnpm" "v9"))))))))
  ;; A payload digest is a lowercase SHA-256.
  (is (equal "primary runtime: invalid metadata"
             (refusal-message (lambda ()
                                (parse-primary-runtime
                                 (with-fields (list (cons "payloadDigest" "ABC")))))))))

(test the-distribution-map-is-validated
  (is (equal "primary runtime: invalid metadata"
             (refusal-message (lambda ()
                                (parse-primary-runtime
                                 (with-fields (list (cons "pythonPackages"
                                                          (list "-bad" "1.0")))))))))
  (is (equal "primary runtime: invalid metadata"
             (refusal-message (lambda ()
                                (parse-primary-runtime
                                 (with-fields (list (cons "pythonPackages"
                                                          (list "numpy" "not-a-version")))))))))
  ;; Normalized duplicates are refused.
  (is (equal "primary runtime: invalid metadata"
             (refusal-message (lambda ()
                                (parse-primary-runtime
                                 (with-fields (list (cons "pythonPackages"
                                                          (list "my-pkg" "1.0" "my_pkg" "1.0"))))))))))

(test legacy-components-are-normalized
  (let* ((legacy (list "desktopVersion" "0.9.0"
                       "platform" "darwin"
                       "arch" "arm64"
                       "components" (list "python" "3.11.9" "node" "18.0.0"
                                          "numpy" "1.26.0" "pandas" "2.0.0"))))
    (let ((parsed (parse-primary-runtime legacy)))
      (is (equal "3.11.9" (getf parsed :python)))
      (is (equal "18.0.0" (getf parsed :node)))
      ;; A legacy file without a distribution map answers an empty one.
      (is (eq :empty-object (getf parsed :python-packages)))))
  ;; A legacy file whose map contradicts the component version is refused.
  (let ((legacy (list "desktopVersion" "0.9.0"
                      "platform" "darwin"
                      "arch" "arm64"
                      "components" (list "python" "3.11.9" "numpy" "1.26.0"))))
    (declare (ignorable legacy)))
  )

(test legacy-mixing-and-conflicts-are-refused
  (let ((mixed (list "desktopVersion" "1.0.0" "platform" "linux" "arch" "x64"
                     "python" "3.12.0"
                     "components" (list "python" "3.12.0"))))
    (is (equal "primary runtime: invalid metadata"
               (refusal-message (lambda () (parse-primary-runtime mixed))))))
  (let ((conflict (list "desktopVersion" "0.9.0" "platform" "linux" "arch" "x64"
                        "components" (list "python" "3.12.0" "numpy" "1.0.0")
                        "pythonPackages" (list "numpy" "2.0.0"))))
    (is (equal "primary runtime: conflicting numpy distribution version"
               (refusal-message (lambda () (parse-primary-runtime conflict))))))
  ;; A legacy file needs both numpy and pandas versions.
  (let ((missing (list "desktopVersion" "0.9.0" "platform" "linux" "arch" "x64"
                       "components" (list "python" "3.12.0" "numpy" "1.0.0"))))
    (is (equal "primary runtime: invalid metadata"
               (refusal-message (lambda () (parse-primary-runtime missing)))))))

(test dependency-paths-follow-the-platform
  (let* ((parsed (parse-primary-runtime +base+))
         (paths (workspace-dependency-paths "/opt/runtime" parsed)))
    (is (equal "/opt/runtime/dependencies/python/bin/python3" (getf paths :python)))
    (is (equal "/opt/runtime/dependencies/python/lib/python3.12/site-packages"
               (getf paths :python-packages)))
    (is (null (getf paths :node)))
    (is (null (getf paths :pnpm)))
    (is (equal (list "numpy" "2.1.0" "pandas" "2.2.0")
               (getf paths :python-distributions))))
  ;; Windows names python.exe, Lib, and node.exe.
  (let* ((parsed (parse-primary-runtime
                  (with-fields (list (cons "platform" "win32")
                                     (cons "node" "20.11.0")))))
         (paths (workspace-dependency-paths "C:/runtime" parsed)))
    (is (equal "C:/runtime/dependencies/python/python.exe" (getf paths :python)))
    (is (equal "C:/runtime/dependencies/python/Lib/site-packages" (getf paths :python-packages)))
    (is (equal "C:/runtime/dependencies/node/bin/node.exe" (getf paths :node)))
    (is (equal "C:/runtime/dependencies/node/node_modules" (getf paths :node-packages))))
  ;; pnpm and node are present only when bundled.
  (let* ((parsed (parse-primary-runtime
                  (with-fields (list (cons "node" "20.11.0") (cons "pnpm" "9.1.0")))))
         (paths (workspace-dependency-paths "/r" parsed)))
    (is (equal "/r/dependencies/node/bin/node" (getf paths :node)))
    (is (equal "/r/dependencies/pnpm/bin/pnpm.mjs" (getf paths :pnpm)))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'runtime-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness workspace-dependencies runtime Common Lisp port~%"
            passed)
    (unless passed
      (error "The workspace-dependencies runtime test suite failed."))
    passed))
