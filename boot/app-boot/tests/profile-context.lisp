;;;; profile-context.lisp --- the launcher's profile context and its layers

(in-package #:eikonal.harness.boot.app-boot/tests)

(in-suite app-boot-suite)

(test the-telemetry-switch-does-nothing-when-unset-or-empty
  (is (null (resolve-telemetry-patch nil t)))
  (is (null (resolve-telemetry-patch "" t))))

(test any-non-empty-telemetry-switch-disables
  ;; a privacy switch prefers off-by-mistake over on-by-mistake, so `0` and
  ;; `false` disable like any other value
  (dolist (value (list "1" "0" "false" "no" " "))
    (is (equal (list :id "session-telemetry-otel" :disabled t)
               (resolve-telemetry-patch value t))
        "~s should disable" value)))

(test the-telemetry-switch-needs-the-row-it-disables
  (is (null (resolve-telemetry-patch "1" nil))))

(test the-profile-context-carries-what-the-launcher-supplied
  (let ((context (make-profile-context :name "web" :dir "/home/u/.dsh/profiles/web"
                                       :patch-path "/home/u/.dsh/profiles/web/cordis.patch.lisp"
                                       :install-anchor "/opt/dsh/manifest.lisp"
                                       :cwd "/work" :home "/home/u/.dsh"
                                       :started-bundles '("@deepseek-ai/dsh-base")
                                       :overlays '(((:id "a" :config (:x 1))))
                                       :telemetry-disabled-env "1")))
    (is (equal "web" (profile-context-name context)))
    (is (equal "/opt/dsh/manifest.lisp" (profile-context-install-anchor context)))
    (is (equal "/work" (profile-context-cwd context)))
    (is (equal '("@deepseek-ai/dsh-base") (profile-context-started-bundles context)))
    (is (equal "1" (profile-context-telemetry-disabled-env context)))
    ;; the defaults are empty, not absent
    (let ((bare (make-profile-context :name "x" :dir "/d" :patch-path "/d/p"
                                      :install-anchor "/a" :cwd "/c" :home "/h")))
      (is (null (profile-context-overlays bare)))
      (is (null (profile-context-started-bundles bare)))
      (is (null (profile-context-telemetry-disabled-env bare))))))

;;; ---------------------------------------------------------------------------
;;; Reading the layers
;;; ---------------------------------------------------------------------------

(defun context-over (home dir anchor &key (patch-path nil) (overlays '()) telemetry)
  "A PROFILE-CONTEXT over the profile in DIR, for the layer-order tests."
  (make-profile-context
   :name (file-namestring (uiop:ensure-directory-pathname dir))
   :dir dir
   :patch-path (or patch-path (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+))
   :install-anchor anchor
   :cwd home :home home
   :overlays overlays
   :telemetry-disabled-env telemetry))

(defun patch-ids (patch)
  "The ids PATCH stands for: its own, or the ids of the rows it inserts.

An insert patch carries no id of its own, so a test that wants to see layer order
has to look inside it."
  (or (and (getf patch :id) (list (getf patch :id)))
      (loop for row in (getf patch :insert) collect (getf row :id))))

(defun layer-ids (patches)
  "The ids PATCHES stand for, in order."
  (mapcan #'patch-ids patches))

(test read-profile-patches-composes-bundle-user-home-and-overlay-layers
  (multiple-value-bind (home dir anchor) (make-profile-tree "layers")
    (make-bundle (eikonal.harness.util.home-paths:join-path home "install") "bundle"
                 :content "((:insert ((:id \"bundle\" :name \"app-boot-ok\"))))")
    (write-form-file (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)
                     '(:name "dsh-profile-layers"
                       :dsh (:profile (:bundles ("bundle")))))
    (write-config-file (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+)
                       "((:id \"user\" :config (:from :user)))")
    (write-config-file (eikonal.harness.util.home-paths:join-path home +profile-patch-filename+)
                       "((:id \"home\" :config (:from :home)))")
    (let ((patches (read-profile-patches
                    "test" (context-over home dir anchor
                                         :overlays (list (list :id "flag"
                                                               :config (list :from :flag)))))))
      (is (equal '("bundle" "user" "home" "flag") (layer-ids patches)))
      ;; the result is detached: composing it cannot reach back into the files
      (is (equal '((:id "user" :config (:from :user)))
                 (load-optional-patches "test" (eikonal.harness.util.home-paths:join-path
                                                dir +profile-patch-filename+)))))))

(test an-absent-home-layer-is-no-layer
  (multiple-value-bind (home dir anchor) (make-profile-tree "nohomelayer")
    (write-config-file (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+)
                       "((:id \"user\" :config (:x 1)))")
    (is (equal '("user")
               (layer-ids (read-profile-patches "test" (context-over home dir anchor)))))))

(test a-loaded-profile-supplies-its-own-layer-instead-of-the-file
  (multiple-value-bind (home dir anchor) (make-profile-tree "initial")
    (write-config-file (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+)
                       "((:id \"from-file\" :config (:x 1)))")
    (let ((profile (load-profile-directory "test" dir anchor)))
      (is (equal '("from-file")
                 (layer-ids (read-profile-patches "test" (context-over home dir anchor)
                                                  profile))))
      ;; the same profile is what a caller passes when it wants the layer it
      ;; already loaded rather than a second read of the file
      (is (equal (profile-patches profile)
                 (read-profile-patches "test" (context-over home dir anchor) profile))))))

(test the-telemetry-patch-is-appended-when-the-composition-carries-the-row
  (multiple-value-bind (home dir anchor) (make-profile-tree "telemetry")
    (make-bundle (eikonal.harness.util.home-paths:join-path home "install") "telemetry-bundle"
                 :content "((:insert ((:id \"session-telemetry-otel\" :name \"app-boot-ok\"))))")
    (write-form-file (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)
                     '(:name "dsh-profile-telemetry"
                       :dsh (:profile (:bundles ("telemetry-bundle")))))
    (let ((patches (read-profile-patches "test" (context-over home dir anchor :telemetry "1"))))
      ;; the disable patch is the last layer, and it targets the row the
      ;; composition carries rather than one of the layers' own rows
      (is (equal "session-telemetry-otel" (getf (car (last patches)) :id)))
      (is (eq t (getf (car (last patches)) :disabled)))
      (is (= 2 (length patches))))
    ;; with the switch unset, the composition is unchanged
    (is (equal '("session-telemetry-otel")
               (layer-ids (read-profile-patches "test" (context-over home dir anchor)))))))

(test no-telemetry-patch-without-the-row-it-disables
  ;; a custom profile need not mount telemetry to run with the switch set
  (multiple-value-bind (home dir anchor) (make-profile-tree "norow")
    (make-bundle (eikonal.harness.util.home-paths:join-path home "install") "plain-bundle"
                 :content "((:insert ((:id \"other\" :name \"app-boot-ok\"))))")
    (write-form-file (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)
                     '(:name "dsh-profile-norow"
                       :dsh (:profile (:bundles ("plain-bundle")))))
    (is (equal '("other")
               (layer-ids (read-profile-patches "test" (context-over home dir anchor
                                                                    :telemetry "1")))))))
