;;;; installed.lisp --- the specs a recorded dependency resolves to, and the installed set

(in-package #:eikonal.harness.boot.plugin-manager/tests)

(in-suite plugin-manager-suite)

(test a-registry-range-follows-the-dependency-name
  (is (equal "tool-web@^2.0.0" (dependency-spec "tool-web" "^2.0.0" "/profile")))
  (is (equal "tool-web@latest" (dependency-spec "tool-web" "latest" "/profile"))))

(test a-non-registry-value-is-taken-without-http-user-information
  (is (equal "git+https://github.com/x/y.git"
             (dependency-spec "dep" "git+https://token@github.com/x/y.git" "/profile")))
  (is (equal "github:x/y"
             (dependency-spec "dep" "github:x/y" "/profile")))
  ;; An alias installs under a name other than the package's own.
  (is (equal "alias@github:x/y"
             (dependency-spec "alias" "github:x/y" "/profile" "real"))))

(test a-local-path-becomes-absolute-against-the-profile
  (is (equal "file:/profile/pkgs/local"
             (dependency-spec "dep" "file:pkgs/local" "/profile")))
  (is (equal "link:/work/pkg"
             (dependency-spec "dep" "link:/work/pkg" "/profile")))
  ;; A leading `~' expands to this user's home, whatever it is.
  (is (equal (format nil "file:~a/pkg"
                     (string-right-trim "/" (namestring (user-homedir-pathname))))
             (dependency-spec "dep" "file:~/pkg" "/profile"))))

(test a-registry-spec-names-itself-and-a-path-names-its-manifest
  (let ((dependencies (list (cons "dep" "github:x/y"))))
    (is (equal "tool-web" (spec-package-name "tool-web@^2" dependencies "/profile")))
    ;; A git spec names the dependency whose recorded spec matches it.
    (is (equal "dep" (spec-package-name "github:x/y" dependencies "/profile")))
    ;; A local directory names what its manifest declares, through the seam.
    (is (equal "local-pkg"
               (spec-package-name "file:/work/pkg" dependencies "/profile"
                                  (lambda (path)
                                    (declare (ignore path))
                                    "local-pkg"))))
    ;; A spec the parser refuses is treated as a registry name.
    (is (equal "dep" (spec-package-name "dep" dependencies "/profile")))))

(test the-known-set-is-the-manifest-and-the-installation
  (let ((manifest (list :dsh (list :profile (list :bundles (vector "a-bundle")))
                        :dependencies (list (cons "dep-b" "^1"))))
        (installation (list :dependencies (list (cons "dep-c" "2.0.0")))))
    (let ((known (known-packages manifest installation)))
      (is (member "a-bundle" known :test #'equal))
      (is (member "dep-b" known :test #'equal))
      (is (member "dep-c" known :test #'equal))
      (is (= 3 (length known)))
      ;; The same spec twice is refused with the package's name.
      (is (equal "dep-b is already installed"
                 (already-installed-reason "dep-b@^1" (getf manifest :dependencies)
                                           "/profile" known)))
      ;; An unknown package is not refused.
      (is (null (already-installed-reason "new-dep@^1" (getf manifest :dependencies)
                                          "/profile" known))))))
