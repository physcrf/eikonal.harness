;;;; profile.lisp --- profile directories, manifests, and layer composition

(in-package #:eikonal.harness.boot.app-boot/tests)

(in-suite app-boot-suite)

;;; ---------------------------------------------------------------------------
;;; Resolving a profile directory
;;; ---------------------------------------------------------------------------

(test a-profile-directory-is-the-home-under-profiles-and-the-name
  (is (equal "/home/u/.dsh/profiles/web"
             (resolve-profile-dir "web" "/home/u/.dsh")))
  ;; a trailing separator on the home is not doubled
  (is (equal "/home/u/.dsh/profiles/web"
             (resolve-profile-dir "web" "/home/u/.dsh/"))))

(test a-profile-name-is-one-path-component
  ;; the empty string would name the profiles directory itself
  (dolist (name (list "" "a/b" "a\\b" "." ".." "node_modules"))
    (is (search "invalid profile name"
                (handler-case (progn (resolve-profile-dir name "/home/u/.dsh") "")
                  (error (condition) (princ-to-string condition))))
        "~s should be refused" name)))

(test the-profile-directory-defaults-to-the-harness-home
  (let ((home (profile-home "defaults")))
    (with-dsh-home (home)
      (is (equal (eikonal.harness.util.home-paths:join-path home "profiles" "web")
                 (resolve-profile-dir "web"))))))

;;; ---------------------------------------------------------------------------
;;; Initializing a profile
;;; ---------------------------------------------------------------------------

(test init-profile-writes-a-manifest-and-an-empty-patch-layer
  (let* ((home (profile-home "init"))
         (dir (eikonal.harness.util.home-paths:join-path home "profiles" "web")))
    (init-profile dir '("@deepseek-ai/dsh-base" "@deepseek-ai/dsh-web-app"))
    (let ((manifest (read-profile-manifest "test" dir)))
      (is (equal "dsh-profile-web" (getf manifest :name)))
      (is (eq t (getf manifest :private)))
      (is (null (getf manifest :dependencies)))
      (is (equal '("@deepseek-ai/dsh-base" "@deepseek-ai/dsh-web-app")
                 (manifest-bundles manifest))))
    ;; the user layer exists and holds no patches, which is a valid layer
    (is (null (load-overlay-patches "test" (eikonal.harness.util.home-paths:join-path
                                            dir +profile-patch-filename+))))
    ;; no package manager is configured, so there is no pnpm workspace file
    (is (null (probe-file (eikonal.harness.util.home-paths:join-path dir "pnpm-workspace.yaml"))))))

(test init-profile-never-touches-a-file-that-is-already-there
  (let* ((home (profile-home "reinit"))
         (dir (eikonal.harness.util.home-paths:join-path home "profiles" "web"))
         (manifest-path (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+))
         (patch-path (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+)))
    (init-profile dir '("first"))
    (write-form-file manifest-path '(:name "hand-written" :dsh (:profile (:bundles ("second")))))
    (write-config-file patch-path "((:id \"kept\" :config (:x 1)))")
    (init-profile dir '("third"))
    (is (equal "hand-written" (getf (read-profile-manifest "test" dir) :name)))
    (is (equal '(("second")) (list (manifest-bundles (read-profile-manifest "test" dir)))))
    (is (equal '((:id "kept" :config (:x 1)))
               (load-overlay-patches "test" patch-path)))))

;;; ---------------------------------------------------------------------------
;;; Reading and writing a manifest
;;; ---------------------------------------------------------------------------

(test a-manifest-round-trips-through-the-writer
  (let* ((home (profile-home "roundtrip"))
         (dir (eikonal.harness.util.home-paths:join-path home "profiles" "web"))
         (manifest '(:name "dsh-profile-web" :private t :dependencies ()
                     :dsh (:profile (:bundles ("@scope/one" "two"))))))
    (ensure-directories-exist (uiop:ensure-directory-pathname dir))
    (write-profile-manifest dir manifest)
    (is (equal manifest (read-profile-manifest "test" dir)))))

(test a-manifest-that-is-not-a-property-list-is-refused
  (let* ((home (profile-home "shape"))
         (dir (eikonal.harness.util.home-paths:join-path home "profiles" "web"))
         (manifest-path (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)))
    (ensure-directories-exist (uiop:ensure-directory-pathname dir))
    ;; a bare number, a list of names, and a list of configuration rows are all
    ;; something other than a manifest
    (dolist (text (list "42" "(\"a\" \"b\")" "((:id \"a\"))"))
      (write-config-file manifest-path text)
      (is (search "must hold a plist"
                  (handler-case (progn (read-profile-manifest "test" dir) "")
                    (error (condition) (princ-to-string condition))))
          "~a should be refused" text))))

(test an-unreadable-manifest-is-reported-rather-than-skipped
  (let* ((home (profile-home "unreadable"))
         (dir (eikonal.harness.util.home-paths:join-path home "profiles" "web"))
         (manifest-path (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)))
    (ensure-directories-exist (uiop:ensure-directory-pathname dir))
    (is (search "failed to read profile manifest"
                (handler-case (progn (read-profile-manifest "test" dir) "")
                  (error (condition) (princ-to-string condition)))))
    (write-config-file manifest-path "((:name \"unbalanced\"")
    (is (search "cannot be read as data"
                (handler-case (progn (read-profile-manifest "test" dir) "")
                  (error (condition) (princ-to-string condition)))))))

(test the-manifest-accessors-answer-nil-for-what-a-manifest-omits
  (is (null (manifest-bundles '(:name "x"))))
  (is (null (manifest-bundles '(:name "x" :dsh ()))))
  (is (null (manifest-bundles '(:name "x" :dsh (:profile ())))))
  (is (null (manifest-bundle-patch '(:name "x"))))
  (is (null (manifest-bundle-patch '(:name "x" :dsh (:profile (:bundles ())))))))

;;; ---------------------------------------------------------------------------
;;; Migrating a retired shipped tuple
;;; ---------------------------------------------------------------------------

(test a-retired-installation-tuple-is-normalized-to-the-shipped-template
  (let* ((home (profile-home "retired"))
         (dir (eikonal.harness.util.home-paths:join-path home "profiles" "headless"))
         (manifest-path (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)))
    (ensure-directories-exist (uiop:ensure-directory-pathname dir))
    (write-form-file manifest-path
                     '(:name "dsh-profile-headless" :private t
                       :dependencies (("kept" . "1.0.0"))
                       :dsh (:profile (:bundles ("@deepseek-ai/dsh-base"
                                                 "@deepseek-ai/dsh-web-app"
                                                 "@deepseek-ai/dsh-headless")))))
    (let ((normalized (normalize-shipped-profile
                       "headless" dir (read-profile-manifest "test" dir))))
      (is (equal '("@deepseek-ai/dsh-base" "@deepseek-ai/dsh-headless")
                 (manifest-bundles normalized)))
      ;; everything else is preserved, and the file on disk was rewritten
      (is (equal '(("kept" . "1.0.0")) (getf normalized :dependencies)))
      (is (equal '("@deepseek-ai/dsh-base" "@deepseek-ai/dsh-headless")
                 (manifest-bundles (read-profile-manifest "test" dir)))))))

(test any-other-bundle-list-is-left-alone
  (let* ((home (profile-home "other"))
         (dir (eikonal.harness.util.home-paths:join-path home "profiles" "headless"))
         (manifest-path (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)))
    (ensure-directories-exist (uiop:ensure-directory-pathname dir))
    (dolist (bundles (list '("only-one")
                           ;; the retired tuple in the wrong order is not the tuple
                           '("@deepseek-ai/dsh-headless" "@deepseek-ai/dsh-base"
                             "@deepseek-ai/dsh-web-app")
                           '("@deepseek-ai/dsh-base" "@deepseek-ai/dsh-web-app")))
      (write-form-file manifest-path (list :name "dsh-profile-headless"
                                          :dsh (list :profile (list :bundles bundles))))
      (is (equal bundles
                 (manifest-bundles
                  (normalize-shipped-profile "headless" dir
                                             (read-profile-manifest "test" dir)))))))
  ;; a profile with no shipped template is never touched either
  (let* ((home (profile-home "untemplated"))
         (dir (eikonal.harness.util.home-paths:join-path home "profiles" "mine"))
         (manifest-path (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)))
    (ensure-directories-exist (uiop:ensure-directory-pathname dir))
    (write-form-file manifest-path '(:name "dsh-profile-mine"
                                     :dsh (:profile (:bundles ("a" "b")))))
    (is (equal '("a" "b")
               (manifest-bundles
                (normalize-shipped-profile "mine" dir (read-profile-manifest "test" dir)))))))

;;; ---------------------------------------------------------------------------
;;; Resolving a bundle
;;; ---------------------------------------------------------------------------

(test a-bundle-resolves-from-the-installation-first
  (multiple-value-bind (home dir anchor) (make-profile-tree "anchor")
    (declare (ignore dir))
    (let ((install-root (eikonal.harness.util.home-paths:join-path home "install")))
      (make-bundle install-root "shared" :content "((:id \"install\"))")
      (make-bundle (eikonal.harness.util.home-paths:join-path home "profiles" "anchor")
                   "shared" :content "((:id \"profile\"))")
      (is (equal (eikonal.harness.util.home-paths:join-path install-root "shared")
                 (resolve-bundle-dir "test" "shared" anchor
                                     (eikonal.harness.util.home-paths:join-path home "profiles" "anchor")))))))

(test a-bundle-the-installation-lacks-resolves-from-the-profile
  (multiple-value-bind (home dir anchor) (make-profile-tree "local")
    (declare (ignore home))
    (make-bundle dir "@scope/pkg")
    (is (equal (eikonal.harness.util.home-paths:join-path dir "@scope/pkg")
               (resolve-bundle-dir "test" "@scope/pkg" anchor dir)))))

(test a-bundle-nothing-carries-is-reported
  (multiple-value-bind (home dir anchor) (make-profile-tree "missing")
    (declare (ignore home))
    (is (search "cannot resolve profile bundle"
                (handler-case (progn (resolve-bundle-dir "test" "absent" anchor dir) "")
                  (error (condition) (princ-to-string condition)))))))

;;; ---------------------------------------------------------------------------
;;; Loading a profile
;;; ---------------------------------------------------------------------------

(test a-loaded-profile-holds-every-layer-in-bundle-order
  (multiple-value-bind (home dir anchor) (make-profile-tree "ordered")
    (let ((install-root (eikonal.harness.util.home-paths:join-path home "install")))
      (make-bundle install-root "first" :content "((:insert ((:id \"a\" :name \"app-boot-ok\"))))")
      (make-bundle install-root "second" :content "((:insert ((:id \"b\" :name \"app-boot-ok\"))))")
      (write-form-file (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)
                       (list :name "dsh-profile-ordered"
                             :dsh (list :profile (list :bundles '("second" "first")))))
      (write-config-file (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+)
                         "((:id \"user\" :config (:x 1)))")
      (let ((profile (load-profile-directory "test" dir anchor)))
        (is (equal "ordered" (profile-name profile)))
        (is (equal dir (profile-dir profile)))
        (is (equal '("second" "first")
                   (mapcar #'profile-layer-package-name (profile-layers profile))))
        (is (equal '((:insert ((:id "b" :name "app-boot-ok"))))
                   (profile-layer-patches (first (profile-layers profile)))))
        ;; the declared `./` is normalized away, as path.join would
        (is (equal (eikonal.harness.util.home-paths:join-path install-root "second" "cordis.patch.lisp")
                   (profile-layer-patch-path (first (profile-layers profile)))))
        (is (equal '((:id "user" :config (:x 1))) (profile-patches profile)))))))

(test a-bundle-that-declares-no-layer-fails-the-load
  (multiple-value-bind (home dir anchor) (make-profile-tree "bundleless")
    (make-bundle (eikonal.harness.util.home-paths:join-path home "install") "plain" :declares nil)
    (write-form-file (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)
                     '(:name "dsh-profile-bundleless"
                       :dsh (:profile (:bundles ("plain")))))
    (is (search "declares no eikonal.harness.bundle"
                (handler-case (progn (load-profile-directory "test" dir anchor) "")
                  (error (condition) (princ-to-string condition)))))))

(test the-user-layer-can-be-skipped
  (multiple-value-bind (home dir anchor) (make-profile-tree "nolayer")
    (declare (ignore home))
    (write-config-file (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+)
                       "((:id \"user\" :config (:x 1)))")
    (is (equal '((:id "user" :config (:x 1)))
               (profile-patches (load-profile-directory "test" dir anchor))))
    (is (null (profile-patches (load-profile-directory "test" dir anchor
                                                       :user-layer nil))))
    ;; a profile with no user layer at all is a profile, not a failure
    (delete-file (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+))
    (is (null (profile-patches (load-profile-directory "test" dir anchor))))))

(test load-profile-initializes-a-shipped-template-on-first-use
  (let* ((home (profile-home "template"))
         (anchor (eikonal.harness.util.home-paths:join-path home "install" +profile-manifest-filename+)))
    (ensure-directories-exist (uiop:ensure-directory-pathname
                               (eikonal.harness.util.home-paths:join-path home "install")))
    (write-form-file anchor '(:name "dsh-installation" :version "1.0.0"))
    (make-bundle (eikonal.harness.util.home-paths:join-path home "install") "@deepseek-ai/dsh-base")
    (make-bundle (eikonal.harness.util.home-paths:join-path home "install") "@deepseek-ai/dsh-web-app")
    (let ((profile (load-profile "test" "web" anchor :home home)))
      (is (equal "web" (profile-name profile)))
      (is (equal '("@deepseek-ai/dsh-base" "@deepseek-ai/dsh-web-app")
                 (mapcar #'profile-layer-package-name (profile-layers profile))))
      ;; the initialized profile is on disk, so a second load reads it
      (is (equal '("@deepseek-ai/dsh-base" "@deepseek-ai/dsh-web-app")
                 (mapcar #'profile-layer-package-name
                         (profile-layers (load-profile "test" "web" anchor :home home))))))))

(test load-profile-reports-a-name-no-template-covers
  (let* ((home (profile-home "unknown"))
         (anchor (eikonal.harness.util.home-paths:join-path home "install" +profile-manifest-filename+)))
    (is (search "does not exist"
                (handler-case (progn (load-profile "test" "mine" anchor :home home) "")
                  (error (condition) (princ-to-string condition)))))))

;;; ---------------------------------------------------------------------------
;;; Composing the layers
;;; ---------------------------------------------------------------------------

(test compose-entries-applies-the-layers-in-order
  (is (null (compose-entries '())))
  ;; an insert layer adds a row, and a later override reaches the row it added
  (is (equal '((:id "a" :name "app-boot-ok" :config (:level 2)))
             (compose-entries
              (list (list (list :insert (list (list :id "a" :name "app-boot-ok"))))
                    (list (list :id "a" :config (list :level 2))))))))

(test compose-entries-reports-an-unmatched-patch-through-its-sink
  (let ((warnings '()))
    (compose-entries (list (list (list :id "absent" :config (list :x 1))))
                     (lambda (line) (push line warnings)))
    (is (= 1 (length warnings)))
    ;; the include's `%C` placeholder is replaced by the code it stood for
    (is (search "\"absent\"" (first warnings)))
    (is (not (search "%C" (first warnings))))
    ;; the default sink is silent, because a boot reports these itself
    (is (null (compose-entries (list (list (list :id "absent" :config (list :x 1)))))))))

(test compose-entries-does-not-disturb-the-layers-it-was-given
  (let* ((layer (list (list :insert (list (list :id "a" :name "app-boot-ok")))))
         (snapshot (cosmokit:clone layer))
         (first-result (compose-entries (list layer)))
         (second-result (compose-entries (list layer))))
    (is (equal snapshot layer))
    ;; each call composes its own rows, so a later one cannot rewrite an earlier
    (is (not (eq (first first-result) (first second-result))))
    (setf (getf (first first-result) :config) (list :changed t))
    (is (null (getf (first second-result) :config)))))

;;; ---------------------------------------------------------------------------
;;; Writing the bundle list back
;;; ---------------------------------------------------------------------------

(test write-profile-bundles-replaces-the-list-and-keeps-the-rest
  (let* ((home (profile-home "writebundles"))
         (dir (eikonal.harness.util.home-paths:join-path home "profiles" "web"))
         (manifest-path (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)))
    (ensure-directories-exist (uiop:ensure-directory-pathname dir))
    (write-form-file manifest-path
                     '(:name "dsh-profile-web" :private t
                       :dependencies (("kept" . "^1.0.0"))
                       :dsh (:profile (:bundles ("old") :note "kept"))))
    (let ((written (write-profile-bundles dir (read-profile-manifest "test" dir) '("new"))))
      (is (equal '("new") (manifest-bundles written)))
      (is (equal '(("kept" . "^1.0.0")) (getf written :dependencies)))
      ;; a sibling field of the bundle list survives
      (is (equal "kept" (getf (getf (getf written :dsh) :profile) :note)))
      (is (equal written (read-profile-manifest "test" dir))))))

;;; ---------------------------------------------------------------------------
;;; Platform admission
;;; ---------------------------------------------------------------------------

(test a-bundle-platform-declaration-is-an-allowlist
  (is (equal '("darwin")
             (manifest-bundle-platforms
              '(:dsh (:bundle (:patch "./p" :platforms ("darwin")))))))
  ;; A bundle that declares none loads everywhere.
  (is (null (manifest-bundle-platforms '(:dsh (:bundle (:patch "./p"))))))
  (is (bundle-platform-supported-p nil "linux"))
  (is (bundle-platform-supported-p '() "linux"))
  (is (bundle-platform-supported-p '("darwin" "win32") "darwin"))
  (is (not (bundle-platform-supported-p '("darwin" "win32") "linux"))))

(test a-bundle-built-for-another-platform-is-skipped
  ;; The manifest is left alone and the matching bundle still loads, so the same
  ;; profile works on the machine the skipped bundle was built for.
  (multiple-value-bind (home dir anchor) (make-profile-tree "platforms"
                                                            :bundles '("linux-bundle" "mac-bundle"))
    (let ((install-root (eikonal.harness.util.home-paths:join-path home "install")))
      (make-bundle install-root "linux-bundle" :content "()")
      (make-bundle install-root "mac-bundle" :platforms '("darwin") :content "()")
      (let ((profile (load-profile-directory "test" dir anchor)))
        (is (equal '("linux-bundle")
                   (mapcar #'profile-layer-package-name (profile-layers profile))))
        (is (equal '("mac-bundle") (profile-skipped-bundles profile)))))))
