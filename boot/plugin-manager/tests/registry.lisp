;;;; registry.lisp --- the registry plan and failure attribution

(in-package #:eikonal.harness.boot.plugin-manager/tests)

(in-suite plugin-manager-suite)

(test a-registry-url-normalizes-its-host-and-trailing-slash
  (is (equal "https://registry.npmjs.org/" (normalize-registry "https://registry.npmjs.org")))
  (is (equal "https://registry.npmjs.org/" (normalize-registry "https://Registry.NPMJS.org/")))
  (is (equal "https://mirror.example:8080/npm/"
             (normalize-registry "https://Mirror.Example:8080/npm")))
  ;; Not an http(s) URL is refused.
  (signals error (normalize-registry "ftp://mirror.example/"))
  (signals error (normalize-registry "registry.npmjs.org"))
  (is (null (parse-registry-url "file:///tmp/")))
  (is (null (parse-registry-url nil))))

(test a-public-configuration-plans-the-first-registry-then-its-fallbacks
  (let* ((configured (list :registry +official-npm-registry+
                           :fallback-registries (list +npmmirror-registry+)
                           :resolved +official-npm-registry+)))
    (is (equal (list +official-npm-registry+ +npmmirror-registry+)
               (registry-plan nil configured)))
    ;; A requested registry that is one of them is asked first, then the rest.
    (is (equal (list +npmmirror-registry+ +official-npm-registry+)
               (registry-plan +npmmirror-registry+ configured)))
    ;; A requested registry outside the set is asked alone.
    (is (equal (list "https://private.example/")
               (registry-plan "https://private.example/" configured)))))

(test a-private-pnpm-registry-is-asked-alone
  (let ((configured (list :registry :pnpm
                          :fallback-registries (list +npmmirror-registry+)
                          :resolved "https://private.example/")))
    ;; pnpm's own configuration names a private registry, so no public fallback.
    (is (equal '(:pnpm) (registry-plan nil configured)))
    (is (equal '(:pnpm) (registry-plan :pnpm configured))))
  ;; The same when pnpm names nothing at all: it is unknown, so alone.
  (let ((configured (list :registry :pnpm
                          :fallback-registries (list +npmmirror-registry+)
                          :resolved nil)))
    (is (equal '(:pnpm) (registry-plan nil configured)))))

(test only-recoverable-failures-name-another-registry
  ;; A failure kind another registry cannot change is the attempt's own problem.
  (is (eq :other (attribute-failure :invalid-spec "anything" (list :kind :registry))))
  (is (eq :other (attribute-failure :unauthorized "anything" (list :kind :registry))))
  ;; A registry spec has no host of its own, so a recoverable failure is the
  ;; registry's.
  (is (eq :registry (attribute-failure :network "network timeout" (list :kind :registry))))
  (is (eq :registry (attribute-failure :not-found "404" (list :kind :registry))))
  ;; A git or tarball spec whose host is named by a failing error line is the
  ;; host's problem, not the registry's.
  (is (eq :spec-host (attribute-failure :network "fatal: unable to access github.com"
                                       (list :kind :git :host "github.com"))))
  (is (eq :registry (attribute-failure :network "network timeout"
                                      (list :kind :git :host "github.com"))))
  ;; A line that merely mentions the host without being an error does not count.
  (is (eq :registry (attribute-failure :timeout "GET github.com took 30s"
                                      (list :kind :tarball :host "github.com")))))
