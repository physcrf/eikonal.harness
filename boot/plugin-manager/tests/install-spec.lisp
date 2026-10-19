;;;; install-spec.lisp --- reading a spec and classifying a failed run

(in-package #:eikonal.harness.boot.plugin-manager/tests)

(in-suite plugin-manager-suite)

;;; ---------------------------------------------------------------------------
;;; Reading a spec
;;; ---------------------------------------------------------------------------

(test a-registry-name-carries-an-optional-range
  (is (equal '(:kind :registry :spec "dsh-better-sidebar" :name "dsh-better-sidebar")
             (parse-install-spec " dsh-better-sidebar ")))
  (is (equal '(:kind :registry :spec "@acme/dsh-tool@^1.2" :name "@acme/dsh-tool"
               :range "^1.2")
             (parse-install-spec "@acme/dsh-tool@^1.2")))
  (is (equal '(:kind :registry :spec "pkg@latest" :name "pkg" :range "latest")
             (parse-install-spec "pkg@latest"))))

(test an-absolute-path-is-a-path-with-or-without-a-prefix
  (is (equal '(:kind :path :spec "/plugins/dsh-x" :path "/plugins/dsh-x")
             (parse-install-spec "/plugins/dsh-x")))
  (is (equal '(:kind :path :spec "file:/plugins/dsh-x" :path "/plugins/dsh-x")
             (parse-install-spec "file:/plugins/dsh-x")))
  (is (equal '(:kind :path :spec "link:/plugins/dsh-x" :path "/plugins/dsh-x")
             (parse-install-spec "link:/plugins/dsh-x")))
  ;; a tarball on disk is a tarball, and still carries the path it was read from
  (is (equal '(:kind :tarball :spec "/packs/dsh-x-1.0.0.tgz" :path "/packs/dsh-x-1.0.0.tgz")
             (parse-install-spec "/packs/dsh-x-1.0.0.tgz"))))

(test a-git-host-is-a-git-spec-and-a-tarball-url-is-a-tarball
  (dolist (spec '("github:someone/dsh-plugin" "gitlab:a/b#main"
                  "git+ssh://git@github.com/a/b.git" "git://host/a/b"
                  "git@github.com:a/b.git" "https://github.com/a/b"
                  "https://github.com/a/b.git#v1"))
    (is (equal (list :kind :git :spec spec) (parse-install-spec spec))
        "~a should be a git spec" spec))
  (is (equal '(:kind :tarball :spec "https://cdn.example.com/x/y/z/dsh-x-1.0.0.tgz")
             (parse-install-spec "https://cdn.example.com/x/y/z/dsh-x-1.0.0.tgz"))))

(test what-neither-the-registry-nor-a-package-manager-would-take-is-refused
  ;; the spec and the reason are both readable, and the report quotes them
  (dolist (case (list (cons "   " "the package spec must not be empty")
                      (cons "./dsh-x" "a local path must be absolute")
                      (cons "../dsh-x" "a local path must be absolute")
                      (cons "file:./dsh-x" "a local path must be absolute")
                      (cons "https://example.com/not-a-package"
                            "a URL must point at a git repository or a tarball")
                      (cons "Dsh-Upper" "not a package name the registry accepts")
                      (cons ".hidden" "not a package name the registry accepts")
                      (cons "has space" "not a package name the registry accepts")
                      (cons (make-string 215 :initial-element #\a)
                            "not a package name the registry accepts")
                      (cons "pkg@" "a version after @ must not be empty")))
    (let ((refusal (refusal-of (car case))))
      (is (not (null refusal)) "~s should be refused" (car case))
      (is (equal (string-trim '(#\Space #\Tab) (car case))
                 (invalid-install-spec-error-spec refusal)))
      (is (equal (cdr case) (invalid-install-spec-error-reason refusal)))
      (is (equal (format nil "plugin-manager: ~a: ~a"
                         (invalid-install-spec-error-reason refusal)
                         (invalid-install-spec-error-spec refusal))
                 (princ-to-string refusal))))))

(test the-registry-accepts-a-scoped-name-and-refuses-a-leading-dot-or-underscore
  (is (equal "@scope/pkg" (getf (parse-install-spec "@scope/pkg") :name)))
  (is (equal "a.b_c~d-e" (getf (parse-install-spec "a.b_c~d-e") :name)))
  ;; a name of exactly the maximum length is accepted, one more is not
  (is (equal :registry (getf (parse-install-spec (make-string 214 :initial-element #\a))
                             :kind)))
  (is (not (null (refusal-of (make-string 215 :initial-element #\a))))))

;;; ---------------------------------------------------------------------------
;;; Classifying a failed run
;;; ---------------------------------------------------------------------------

(test how-a-run-ended-is-read-before-what-it-printed
  ;; a run that outlived its bound is a timeout whatever it printed on the way
  (is (eq :timeout (classify-install-failure "ENOSPC" :timed-out t)))
  ;; a run that never started is a missing package manager, not a failed fetch
  (is (eq :pnpm-missing (classify-install-failure "" :cause-code "ENOENT")))
  (is (eq :unknown (classify-install-failure "" :cause-code "EACCES"))))

(test the-most-specific-code-in-the-output-decides
  (dolist (case (list (cons "ERR_PNPM_IGNORED_BUILDS  Ignored build scripts: node-pty"
                            :build-blocked)
                      (cons (format nil "npm error code E404~%npm error 404 Not Found - GET https://registry/x")
                            :not-found)
                      (cons "ERR_PNPM_NO_MATCHING_VERSION  No matching version found for x@9"
                            :no-matching-version)
                      (cons "npm error code ETARGET" :no-matching-version)
                      (cons "ENOSPC: no space left on device, write" :disk-full)
                      (cons "EACCES: permission denied, mkdir" :permission)
                      (cons "ERR_PNPM_TARBALL_INTEGRITY  Got sha512-..." :integrity)
                      (cons (format nil "ERR_PNPM_META_FETCH_FAIL  GET https://registry/x: request to https://registry/x failed, reason: getaddrinfo ENOTFOUND registry")
                            :network)
                      (cons "ECONNRESET" :network)
                      (cons "ERR_PNPM_FETCH_502  GET https://registry/x: Bad Gateway" :network)
                      (cons "fatal: unable to access https://github.com/a/b/: Could not resolve host"
                            :network)
                      (cons "exited with 1" :unknown)
                      (cons "" :unknown)))
    (is (eq (cdr case) (classify-install-failure (car case)))
        "~s should classify as ~a" (car case) (cdr case))))

(test the-generic-network-family-loses-to-every-specific-code
  ;; a fetch failure prints its own code and the errno underneath it, so the
  ;; specific code has to be tested first
  (is (eq :not-found (classify-install-failure "ERR_PNPM_FETCH_404 ENOTFOUND")))
  (is (eq :build-blocked (classify-install-failure "Ignored build scripts ECONNRESET"))))
