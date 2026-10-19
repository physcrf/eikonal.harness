;;;; official-install.lisp --- how an official bundle is offered from this installation

(in-package #:eikonal.harness.boot.plugin-manager/tests)

(in-suite plugin-manager-suite)

(defun published-facts ()
  (list :anchor-name "@deepseek-ai/dsh"
        :anchor-path "/app/node_modules/@deepseek-ai/dsh/package.json"
        :dependencies (list (cons "@deepseek-ai/dsh-app-boot" "^1.2.3"))
        :root "/app"))

(defun source-facts (&key (packages nil) (root "/repo") (anchor "/repo/apps/cli/package.json")
                          (root-manifest-p t) (root-name "@deepseek-ai/dsh-root"))
  (list :anchor-name "@deepseek-ai/dsh"
        :anchor-path anchor
        :dependencies (list (cons "@deepseek-ai/dsh-app-boot" "workspace:*"))
        :root-manifest-p root-manifest-p
        :root-name root-name
        :root root
        :packages packages))

(defun source-package (&key (name "@deepseek-ai/dsh-bundle-web-app") (version "1.2.3")
                            (private nil) (bundle t) (directory "/repo/packages/bundle/web-app")
                            (main-exists-p t) (missing-patches nil))
  (list :name name :version version :private private :bundle bundle
        :directory directory :main-exists-p main-exists-p
        :missing-patches missing-patches))

(test a-published-installation-offers-the-published-version
  (let ((target (official-bundle-install-target "@deepseek-ai/dsh-bundle-web-app" "1.2.3"
                                                (published-facts))))
    (is (equal "@deepseek-ai/dsh-bundle-web-app@1.2.3" (getf target :spec)))
    (is (equal "1.2.3" (getf target :version))))
  ;; The source test is the workspace protocol, not the package name alone.
  (is (null (source-installation-p (published-facts)))))

(test a-source-checkout-links-its-workspace-package
  (let* ((facts (source-facts :packages (list (source-package))))
         (target (official-bundle-install-target "@deepseek-ai/dsh-bundle-web-app" "1.2.3" facts)))
    (is (equal "link:/repo/packages/bundle/web-app" (getf target :spec))))
  (is (source-installation-p (source-facts))))

(test an-incomplete-source-checkout-is-refused
  ;; The anchor is not the CLI manifest of a complete root.
  (let ((message (handler-case
                     (progn (official-bundle-install-target
                             "@deepseek-ai/dsh-bundle-web-app" "1.2.3"
                             (source-facts :anchor "/repo/package.json"
                                           :packages (list (source-package))))
                            "")
                   (error (condition) (princ-to-string condition)))))
    (is (search "complete workspace checkout" message)))
  ;; The root manifest is missing.
  (let ((message (handler-case
                     (progn (official-bundle-install-target
                             "@deepseek-ai/dsh-bundle-web-app" "1.2.3"
                             (source-facts :root-manifest-p nil
                                           :packages (list (source-package))))
                            "")
                   (error (condition) (princ-to-string condition)))))
    (is (search "complete workspace checkout" message)))
  ;; The root is a different project.
  (let ((message (handler-case
                     (progn (official-bundle-install-target
                             "@deepseek-ai/dsh-bundle-web-app" "1.2.3"
                             (source-facts :root-name "other"
                                           :packages (list (source-package))))
                            "")
                   (error (condition) (princ-to-string condition)))))
    (is (search "complete workspace checkout" message))))

(test the-workspace-must-hold-exactly-one-such-package
  (let ((message (handler-case
                     (progn (official-bundle-install-target
                             "@deepseek-ai/dsh-bundle-web-app" "1.2.3"
                             (source-facts :packages '()))
                            "")
                   (error (condition) (princ-to-string condition)))))
    (is (search "expected one workspace package" message))
    (is (search "found 0" message)))
  (let ((message (handler-case
                     (progn (official-bundle-install-target
                             "@deepseek-ai/dsh-bundle-web-app" "1.2.3"
                             (source-facts :packages (list (source-package)
                                                           (source-package))))
                            "")
                   (error (condition) (princ-to-string condition)))))
    (is (search "found 2" message))))

(test a-package-that-is-not-a-built-public-bundle-is-refused
  ;; Wrong version.
  (is (search "public bundle at DSH version"
              (handler-case
                  (progn (official-bundle-install-target
                          "@deepseek-ai/dsh-bundle-web-app" "1.2.3"
                          (source-facts :packages (list (source-package :version "1.2.2"))))
                         "")
                (error (condition) (princ-to-string condition)))))
  ;; Private.
  (is (search "public bundle at DSH version"
              (handler-case
                  (progn (official-bundle-install-target
                          "@deepseek-ai/dsh-bundle-web-app" "1.2.3"
                          (source-facts :packages (list (source-package :private t))))
                         "")
                (error (condition) (princ-to-string condition)))))
  ;; No bundle declaration.
  (is (search "public bundle at DSH version"
              (handler-case
                  (progn (official-bundle-install-target
                          "@deepseek-ai/dsh-bundle-web-app" "1.2.3"
                          (source-facts :packages (list (source-package :bundle nil))))
                         "")
                (error (condition) (princ-to-string condition))))))

(test a-missing-runtime-or-patch-is-refused
  (is (search "built runtime is missing"
              (handler-case
                  (progn (official-bundle-install-target
                          "@deepseek-ai/dsh-bundle-web-app" "1.2.3"
                          (source-facts :packages (list (source-package :main-exists-p nil))))
                         "")
                (error (condition) (princ-to-string condition)))))
  (let ((message (handler-case
                     (progn (official-bundle-install-target
                             "@deepseek-ai/dsh-bundle-web-app" "1.2.3"
                             (source-facts :packages (list (source-package
                                                            :missing-patches
                                                            (list "/repo/packages/bundle/web-app/presets/standard.patch.yml")))))
                            "")
                   (error (condition) (princ-to-string condition)))))
    (is (search "bundle patch" message))
    (is (search "standard.patch.yml" message))))
