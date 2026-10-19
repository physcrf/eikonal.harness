;;;; patches.lisp --- the patch layers a boot applies over its configuration

(in-package #:eikonal.harness.boot.app-boot/tests)

(in-suite app-boot-suite)

;;; ---------------------------------------------------------------------------
;;; Reading a patch list
;;; ---------------------------------------------------------------------------

(test a-list-of-patch-rows-is-read-as-it-stands
  (is (equal '((:id "a" :config (:x 1)) (:id "b" :config (:x 2)))
             (parse-patch-list "test" "/base/patches.lisp"
                               "((:id \"a\" :config (:x 1)) (:id \"b\" :config (:x 2)))"
                               "patches")))
  ;; an empty layer is a valid one
  (is (null (parse-patch-list "test" "/base/patches.lisp" "()" "patches"))))

(test a-patch-file-that-is-not-a-list-is-refused
  (is (search "must be a top-level list of loader patch entries"
              (handler-case (progn (parse-patch-list "test" "/base/patches.lisp" "42"
                                                     "patches")
                                   "")
                (error (condition) (princ-to-string condition))))))

(test a-row-that-is-not-a-patch-row-is-refused
  (is (search "must be a plist"
              (handler-case (progn (parse-patch-list "test" "/base/patches.lisp"
                                                     "((:id \"a\") 42)" "patches")
                                   "")
                (error (condition) (princ-to-string condition))))))

(test a-patch-file-that-cannot-be-parsed-is-refused
  (is (search "failed to parse patches"
              (handler-case (progn (parse-patch-list "test" "/base/patches.lisp" "(("
                                                     "patches")
                                   "")
                (error (condition) (princ-to-string condition))))))

;;; ---------------------------------------------------------------------------
;;; Anchoring inserted names
;;; ---------------------------------------------------------------------------

(defun anchored-name (text)
  "The name the single inserted row of TEXT carries after anchoring."
  (getf (first (getf (first (parse-patch-list "test" "/base/dir/patches.lisp" text
                                             "patches"))
                     :insert))
        :name))

(defun anchored-nested-name (text)
  "The name the single row inside TEXT's single inserted group row carries."
  (let* ((patch (first (parse-patch-list "test" "/base/dir/patches.lisp" text "patches")))
         (group-row (first (getf patch :insert))))
    (getf (first (getf group-row :config)) :name)))

(test an-inserted-name-written-as-a-path-is-anchored-beside-its-own-file
  ;; the layer keeps addressing its own sibling files wherever the boot ran from
  (is (equal "/base/dir/plug.lisp"
             (anchored-name "((:insert ((:id \"x\" :name \"./plug.lisp\"))))")))
  (is (equal "/base/plug.lisp"
             (anchored-name "((:insert ((:id \"x\" :name \"../plug.lisp\"))))")))
  (is (equal "/elsewhere/plug.lisp"
             (anchored-name "((:insert ((:id \"x\" :name \"/elsewhere/plug.lisp\"))))"))))

(test an-inserted-name-that-is-a-plugin-name-is-left-alone
  (is (equal "app-boot-ok"
             (anchored-name "((:insert ((:id \"x\" :name \"app-boot-ok\"))))")))
  ;; a name that merely contains a separator is still a name
  (is (equal "app/boot-ok"
             (anchored-name "((:insert ((:id \"x\" :name \"app/boot-ok\"))))"))))

(test an-inserted-groups-own-rows-are-anchored-in-turn
  (is (equal "/base/plug.lisp"
             (anchored-nested-name
              (format nil "((:insert ((:id \"g\" :name \"app-boot-ok\" :group t ~
                       :config ((:id \"y\" :name \"../plug.lisp\"))))))")))))

;;; ---------------------------------------------------------------------------
;;; Optional and overlay layers
;;; ---------------------------------------------------------------------------

(test an-absent-optional-layer-is-no-layer
  (is (null (load-optional-patches "test" "/base/absent-patches.lisp"))))

(test a-present-optional-layer-is-read
  (let ((file (namestring (merge-pathnames "patches.lisp" *directory*))))
    (write-config-file file "((:id \"a\" :config (:x 1)))")
    (is (equal '((:id "a" :config (:x 1))) (load-optional-patches "test" file)))))

(test an-overlay-the-caller-named-must-exist
  (is (search "failed to read overlay"
              (handler-case (progn (load-overlay-patches "test" "/base/absent-overlay.lisp")
                                   "")
                (error (condition) (princ-to-string condition))))))

(test an-overlay-is-read-like-an-optional-layer
  (let ((file (namestring (merge-pathnames "overlay.lisp" *directory*))))
    (write-config-file file "((:id \"a\" :config (:x 1)))")
    (is (equal '((:id "a" :config (:x 1))) (load-overlay-patches "test" file)))))

;;; ---------------------------------------------------------------------------
;;; Applying a generation
;;; ---------------------------------------------------------------------------

(defun mount-test-include (file &optional patches)
  "Mount the root include over FILE on a fresh context.

Returns (VALUES CTX ENTRY), the entry being the one the audit and a profile reload
recognize as the bootstrap include."
  (let ((ctx (cordis:make-context)))
    (cordis-loader:make-loader ctx)
    (values ctx (mount-root-include ctx file patches))))

(test a-profile-reload-without-the-root-include-is-refused
  (is (search "profile reload requires the root Include entry"
              (handler-case (progn (reconcile-profile-patches (cordis:make-context) nil
                                                              "test")
                                   "")
                (error (condition) (princ-to-string condition))))))

(test a-profile-reload-that-changes-nothing-reports-nothing
  (with-config-file (file "((:id \"ok\" :name \"app-boot-ok\"))")
    (multiple-value-bind (ctx entry) (mount-test-include file)
      (is (typep entry 'cordis-loader:entry))
      ;; every entry of the reloaded tree is active, so nothing is reported and
      ;; nothing is rejected
      (is (null (reconcile-profile-patches ctx nil "test"))))))

(test a-required-entry-that-is-inactive-rejects-the-reload
  ;; an explicit enablement target is rejected even when its failure looks like the
  ;; one the generation started from
  (with-config-file (file "((:id \"agent-loop\" :name \"app-boot-fail\"))")
    (multiple-value-bind (ctx entry) (mount-test-include file)
      (declare (ignore entry))
      (is (search "agent-loop"
                  (handler-case (progn (reconcile-profile-patches ctx nil "test"
                                                                  '("agent-loop"))
                                       "")
                    (error (condition) (princ-to-string condition))))))))
