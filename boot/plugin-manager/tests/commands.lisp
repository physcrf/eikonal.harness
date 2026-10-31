;;;; commands.lisp --- the plugin command surface

(in-package #:eikonal.harness.boot.plugin-manager/tests)

(in-suite plugin-manager-suite)

(defun parse-refusal (argv)
  (handler-case (progn (parse-plugin-command argv) nil)
    (plugin-command-error (condition) (plugin-command-error-message condition))))

(test a-command-takes-a-package-name
  (is (equal '(:kind :install :name "dsh-plugin-x")
             (parse-plugin-command '("install" "dsh-plugin-x"))))
  (is (equal '(:kind :remove :name "dsh-plugin-x")
             (parse-plugin-command '("remove" "dsh-plugin-x"))))
  (is (equal '(:kind :list :name nil)
             (parse-plugin-command '("list"))))
  ;; The short forms pnpm users type are mapped.
  (is (eq :install (getf (parse-plugin-command '("add" "x")) :kind)))
  (is (eq :remove (getf (parse-plugin-command '("rm" "x")) :kind))))

(test options-travel-with-the-command
  (let ((command (parse-plugin-command '("install" "x" "--version" "0.2.1"
                                         "--registry" "https://example.test/"))))
    (is (equal "0.2.1" (getf command :version)))
    (is (equal "https://example.test/" (getf command :registry)))))

(test a-malformed-command-is-refused-by-name
  (is (equal "plugin needs a command (install, remove, or list)"
             (parse-refusal '())))
  (is (search "unknown plugin command" (parse-refusal '("upgrade"))))
  (is (equal "install needs a package name" (parse-refusal '("install"))))
  (is (equal "list takes no package name" (parse-refusal '("list" "x"))))
  (is (equal "--version applies to install"
             (parse-refusal '("remove" "x" "--version" "1.0.0"))))
  (is (search "unknown plugin option" (parse-refusal '("list" "--json")))))

(test dispatch-runs-the-matching-seam
  ;; LET*, not LET: the closures must capture the binding that is assigned.
  (let* ((seen '())
         (deps (list :install (lambda (command) (push (list :install command) seen))
                    :remove (lambda (command) (push (list :remove command) seen))
                    :list (lambda () (push :list seen)))))
    (let ((outcome (run-plugin-command (parse-plugin-command '("install" "x")) deps)))
      (is (null (getf outcome :message)))
      (is (eq :ok (getf outcome :status))))
    (is (eq :ok (getf (run-plugin-command (parse-plugin-command '("remove" "x")) deps)
                      :status)))
    (is (eq :ok (getf (run-plugin-command (parse-plugin-command '("list")) deps) :status)))
    (is (= 3 (length seen)))))

(test a-failing-seam-becomes-a-refused-outcome
  (let ((deps (list :install (lambda (command)
                               (declare (ignore command))
                               (error "registry refused the package"))
                    :remove (lambda (command) (declare (ignore command)) nil)
                    :list (lambda () nil))))
    (let ((outcome (run-plugin-command (parse-plugin-command '("install" "x")) deps)))
      (is (eq :refused (getf outcome :status)))
      (is (search "registry refused" (getf outcome :message))))))

;;; ---------------------------------------------------------------------------
;;; Forwarding to pnpm
;;;

(test a-command-forwards-the-pnpm-argv-it-means
  (is (equal '("add" "x") (plugin-pnpm-arguments (parse-plugin-command '("install" "x")))))
  ;; A pinned version rides in the spec, as pnpm spells one.
  (is (equal '("add" "x@0.2.1")
             (plugin-pnpm-arguments
              (parse-plugin-command '("install" "x" "--version" "0.2.1")))))
  (is (equal '("remove" "x") (plugin-pnpm-arguments (parse-plugin-command '("remove" "x")))))
  (is (equal '("list") (plugin-pnpm-arguments (parse-plugin-command '("list")))))
  ;; A stated registry becomes its flag, after the positional arguments.
  (is (equal '("add" "x" "--registry" "https://example.test/")
             (plugin-pnpm-arguments
              (parse-plugin-command '("install" "x" "--registry" "https://example.test/"))))))

(test the-deps-forward-every-command-to-the-runner
  (let* ((calls '())
         (deps (make-plugin-command-deps
                :run (lambda (argv) (push argv calls)))))
    (run-plugin-command (parse-plugin-command '("install" "x")) deps)
    (run-plugin-command (parse-plugin-command '("remove" "y")) deps)
    (run-plugin-command (parse-plugin-command '("list")) deps)
    (is (equal '(("list") ("remove" "y") ("add" "x")) calls))))

(test a-runner-failure-refuses-the-command-with-its-text
  (let ((deps (make-plugin-command-deps
               :run (lambda (argv) (declare (ignore argv)) (error "pnpm exited 1")))))
    (let ((outcome (run-plugin-command (parse-plugin-command '("install" "x")) deps)))
      (is (eq :refused (getf outcome :status)))
      (is (search "pnpm exited 1" (plugin-outcome-text outcome))))))

(test the-report-line-names-the-command
  (is (equal "install ok"
             (plugin-outcome-text (list :kind :install :status :ok))))
  (is (equal "install refused: no such package"
             (plugin-outcome-text (list :kind :install :status :refused
                                        :message "no such package"))))
  (is (equal "dsh plugin add x" (plugin-command-line (parse-plugin-command '("install" "x"))))))

;;; ---------------------------------------------------------------------------
;;; The spawn spec
;;;

(test the-run-spec-names-pnpm-and-the-profile-directory
  (let ((spec (plugin-run-spec (parse-plugin-command '("install" "x")) "/home/u/profiles/tui")))
    ;; The program is a vector element, never a shell line.
    (is (equalp #("pnpm" "add" "x") (getf spec :argv)))
    (is (equal "/home/u/profiles/tui" (getf spec :cwd)))
    ;; Stdin is not a conversation, and the caller's environment is what it passed.
    (is (eq :ignore (getf spec :stdin)))
    (is (null (getf spec :env)))
    (is (equal '(("DSH_HOME" . "/h"))
               (getf (plugin-run-spec (parse-plugin-command '("list")) "/p"
                                      :env '(("DSH_HOME" . "/h")))
                     :env)))))

(test the-runner-forwards-the-spec-to-the-spawn-seam
  ;; LET*: the closure below must capture the binding that is assigned.
  (let* ((spawned '())
         (run (plugin-command-runner (lambda (spec) (push spec spawned) :handle)
                                    "/home/u/profiles/tui")))
    (is (eq :handle (funcall run (parse-plugin-command '("remove" "x")))))
    (is (equalp #("pnpm" "remove" "x") (getf (first spawned) :argv)))))

(test an-official-bundle-is-refused-off-its-declared-platform
  (let* ((calls '())
         (deps (make-plugin-command-deps
                :run (lambda (argv) (push argv calls))
                :platform "linux")))
    (let ((outcome (run-plugin-command
                    (parse-plugin-command '("install" "@deepseek-ai/dsh-cua-bundle"))
                    deps)))
      (is (eq :refused (getf outcome :status)))
      (is (eq :unsupported-platform (getf outcome :code)))
      (is (search "Bundle supports Host platforms darwin"
                  (plugin-outcome-text outcome)))
      (is (search "the DSH Host is running linux" (getf outcome :message))))
    (is (null calls)))
  ;; The same install is admitted on its declared platform.
  (let* ((calls '())
         (deps (make-plugin-command-deps
                :run (lambda (argv) (push argv calls))
                :platform "darwin")))
    (let ((outcome (run-plugin-command
                    (parse-plugin-command '("install" "@deepseek-ai/dsh-cua-bundle"))
                    deps)))
      (is (eq :ok (getf outcome :status)))
      (is (equal '(("add" "@deepseek-ai/dsh-cua-bundle")) calls))))
  ;; A name that is not an official bundle is not platform-gated.
  (let* ((calls '())
         (deps (make-plugin-command-deps
                :run (lambda (argv) (push argv calls))
                :platform "linux")))
    (is (eq :ok (getf (run-plugin-command (parse-plugin-command '("install" "x")) deps)
                      :status)))))
