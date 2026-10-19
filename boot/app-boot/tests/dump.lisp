;;;; dump.lisp --- rendering the configuration a boot would mount

(in-package #:eikonal.harness.boot.app-boot/tests)

(in-suite app-boot-suite)

(defun overlay (label &rest patches)
  "A dump layer named LABEL holding PATCHES."
  (make-config-dump-layer :label label :patches patches))

(test a-dump-with-no-layers-is-the-configuration-with-its-source
  (with-config-file (file "((:id \"a\" :name \"app-boot-ok\"))")
    (let ((text (render-config-dump "test" file nil)))
      ;; the run of rows is wrapped in one list, so what is written is loadable
      (is (char= #\( (char text 0)))
      (is (char= #\) (char text (- (length text) 2))))
      (is (search ";; == config.lisp" text))
      (is (search ":NAME \"app-boot-ok\"" text)))))

(test a-row-a-layer-changed-names-the-layer-that-patched-it
  (with-config-file (file "((:id \"a\" :name \"app-boot-ok\" :config (:level 1)))")
    (let ((text (render-config-dump
                 "test" file
                 (list (overlay "overlay.lisp" (list :id "a" :config (list :level 2)))))))
      (is (search ";; == config.lisp, patched by overlay.lisp" text))
      ;; the effective value is the layer's, which is what makes the dump usable
      (is (search ":LEVEL 2" text))
      (is (not (search ":LEVEL 1" text))))))

(test a-row-a-layer-added-names-that-layer-as-its-source
  (with-config-file (file "((:id \"a\" :name \"app-boot-ok\"))")
    (let ((text (render-config-dump
                 "test" file
                 (list (overlay "overlay.lisp"
                                (list :insert (list (list :id "b" :name "app-boot-ok"))))))))
      (is (search ";; == overlay.lisp" text))
      (is (search ":ID \"b\"" text)))))

(test a-patch-that-matched-no-row-is-reported-through-the-warn-sink
  (with-config-file (file "((:id \"a\" :name \"app-boot-ok\"))")
    (let ((lines '()))
      (render-config-dump "test" file
                          (list (overlay "overlay.lisp" (list :id "nope" :config (list :x 1))))
                          (lambda (line) (push line lines)))
      (is (= 1 (length lines)))
      ;; the layer's own label is what makes the diagnostic attributable
      (is (search "[overlay.lisp]" (first lines)))
      (is (search "nope" (first lines))))))

(test a-configuration-that-cannot-be-read-fails-the-dump
  (is (search "failed to read config"
              (handler-case (progn (render-config-dump "test" "/base/absent.lisp" nil) "")
                (error (condition) (princ-to-string condition))))))

(test a-configuration-that-is-not-a-list-of-rows-fails-the-dump
  (with-config-file (file "42")
    (is (search "must be a top-level list of entries"
                (handler-case (progn (render-config-dump "test" file nil) "")
                  (error (condition) (princ-to-string condition)))))))
