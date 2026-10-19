;;;; dump-layers.lisp --- the layers a configuration dump reads

(in-package #:eikonal.harness.boot.app-boot/tests)

(def-suite dump-layers-suite :description "The layered sources a configuration dump reads.")

(in-suite dump-layers-suite)

(defun loaded-profile (&key (layers '()) (patch-path "/home/u/patch.yml") (patches '()))
  (list :layers layers :patch-path patch-path :patches patches))

(test the-application-order-is-bundles-then-profile-then-home-then-argv
  (let* ((layers (collect-config-dump-layers
                  (loaded-profile
                   :layers (list (list :package-name "bundle-a" :patches (list "a1"))
                                 (list :package-name "bundle-b" :patches (list "b1")))
                   :patches (list "profile-patch"))
                  nil
                  (list "one.yml" "two.yml")
                  :file-exists (lambda (path) (declare (ignore path)) t)
                  :home-patch-path (lambda () "/home/u/.dsh/cordis.patch.yml")
                  :optional-patches (lambda (path)
                                      (declare (ignore path))
                                      (list "home-patch"))
                  :overlay-patches (lambda (path)
                                     (list (format nil "overlay:~a" path)))
                  :resolve (lambda (path) (format nil "/cwd/~a" path))))
         (labels-list (mapcar (lambda (layer) (getf layer :label)) layers)))
    (is (equal '("bundle-a" "bundle-b" "/home/u/patch.yml"
                 "/home/u/.dsh/cordis.patch.yml" "/cwd/one.yml" "/cwd/two.yml")
               (mapcar (lambda (label) (if (stringp label) label (namestring label)))
                       labels-list)))
    (is (equal '("profile-patch") (getf (third layers) :patches)))
    (is (equal '("home-patch") (getf (fourth layers) :patches)))
    (is (equal '("overlay:/cwd/one.yml") (getf (fifth layers) :patches)))))

(test the-default-only-dump-reads-nothing-after-the-bundles
  (let* ((read '())
         (layers (collect-config-dump-layers
                  (loaded-profile :layers (list (list :package-name "bundle-a"
                                                      :patches (list "a1"))))
                  t
                  (list "one.yml")
                  :file-exists (lambda (path) (push path read) t)
                  :home-patch-path (lambda () (push :home read) nil)
                  :optional-patches (lambda (path) (push path read) nil)
                  :overlay-patches (lambda (path) (push path read) nil))))
    (is (= 1 (length layers)))
    ;; Nothing but the bundles was even asked about.
    (is (null read))))

(test an-absent-profile-patch-file-and-home-layer-are-omitted
  (let ((layers (collect-config-dump-layers
                 (loaded-profile :layers '())
                 nil
                 '()
                 :file-exists (lambda (path) (declare (ignore path)) nil)
                 :home-patch-path (lambda () nil))))
    (is (null layers))))

(defun run-dump-layers-tests ()
  (let* ((results (run 'dump-layers-suite))
         (passed (results-status results)))
    (explain! results)
    passed))
