;;;; profile-sanitize.lisp --- recovering a profile without loading it

(in-package #:eikonal.harness.boot.app-boot/tests)

(in-suite app-boot-suite)

(defun read-text (file)
  "The text of FILE."
  (uiop:read-file-string file))

(test sanitizing-moves-the-patch-layer-aside-with-its-text
  (multiple-value-bind (home dir anchor) (make-profile-tree "sanitize")
    (declare (ignore home anchor))
    (let* ((patch-path (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+))
           (text (read-text patch-path))
           (backup (sanitize-profile "test" dir '("@deepseek-ai/dsh-base"))))
      (is (stringp backup))
      (is (search (format nil "~a.bak-" patch-path) backup))
      ;; the layer is moved, not deleted, so a broken one can still be inspected
      (is (null (probe-file patch-path)))
      (is (equal text (read-text backup)))
      ;; the caller's bundles are what the manifest now lists
      (is (equal '("@deepseek-ai/dsh-base")
                 (manifest-bundles (read-profile-manifest "test" dir)))))))

(test sanitizing-keeps-every-other-manifest-field
  (multiple-value-bind (home dir anchor) (make-profile-tree "sanitize-fields")
    (declare (ignore home anchor))
    (write-form-file (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)
                     '(:name "dsh-profile-sanitize-fields" :private t
                       :dependencies (("kept" . "^2.0.0"))
                       :dsh (:profile (:bundles ("old")))))
    (sanitize-profile "test" dir '("new"))
    (let ((manifest (read-profile-manifest "test" dir)))
      (is (equal '("new") (manifest-bundles manifest)))
      (is (equal "dsh-profile-sanitize-fields" (getf manifest :name)))
      (is (equal '(("kept" . "^2.0.0")) (getf manifest :dependencies))))))

(test a-profile-with-no-manifest-still-gets-its-layer-moved-aside
  (multiple-value-bind (home dir anchor) (make-profile-tree "sanitize-nomanifest")
    (declare (ignore home anchor))
    (let ((manifest-path (eikonal.harness.util.home-paths:join-path dir +profile-manifest-filename+)))
      (delete-file manifest-path)
      (let ((backup (sanitize-profile "test" dir '("new"))))
        (is (stringp backup))
        ;; nothing to write the bundles into, so no manifest is invented
        (is (null (probe-file manifest-path)))))))

(test a-profile-with-no-patch-layer-answers-nil
  (multiple-value-bind (home dir anchor) (make-profile-tree "sanitize-nolayer")
    (declare (ignore home anchor))
    (delete-file (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+))
    (is (null (sanitize-profile "test" dir '("@deepseek-ai/dsh-base"))))
    ;; the manifest is still rewritten, because there was one to rewrite
    (is (equal '("@deepseek-ai/dsh-base")
               (manifest-bundles (read-profile-manifest "test" dir))))))

(test a-backup-never-overwrites-an-earlier-one
  (multiple-value-bind (home dir anchor) (make-profile-tree "sanitize-twice")
    (declare (ignore home anchor))
    (let* ((patch-path (eikonal.harness.util.home-paths:join-path dir +profile-patch-filename+))
           (first-backup (sanitize-profile "test" dir '("first"))))
      (write-config-file patch-path "((:id \"second\" :config (:x 2)))")
      (let ((second-backup (sanitize-profile "test" dir '("second"))))
        (is (not (equal first-backup second-backup)))
        (is (equal "()" (read-text first-backup)))
        (is (equal "((:id \"second\" :config (:x 2)))" (read-text second-backup)))
        (is (equal '("second")
                   (manifest-bundles (read-profile-manifest "test" dir))))))))
