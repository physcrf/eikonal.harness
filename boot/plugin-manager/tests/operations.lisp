;;;; operations.lisp --- anchoring package arguments and the profile patch layer

(in-package #:eikonal.harness.boot.plugin-manager/tests)

(in-suite plugin-manager-suite)

;;; ---------------------------------------------------------------------------
;;; Anchoring a package argument
;;; ---------------------------------------------------------------------------

(test a-relative-package-argument-is-anchored-and-nothing-else-is
  (is (equal "/workspace" (anchor-path-spec "." "/workspace")))
  (is (equal "/workspace" (anchor-path-spec ".." "/workspace/project")))
  ;; a `file:` or `link:` prefix is kept as the person wrote it
  (is (equal "file:/workspace/plugin" (anchor-path-spec "file:../plugin" "/workspace/project")))
  (is (equal "link:/workspace/plugin" (anchor-path-spec "link:../plugin" "/workspace/project")))
  ;; a registry spec, a URL and an absolute path are all returned as they stand
  (dolist (argument '("package@1" "https://github.com/a/b" "/plugins/dsh-x" "x/y"))
    (is (equal argument (anchor-path-spec argument "/workspace"))
        "~a should not be anchored" argument)))

;;; ---------------------------------------------------------------------------
;;; The profile patch layer
;;; ---------------------------------------------------------------------------

(defun layer (name text)
  "Write TEXT as the patch layer NAME and return its path."
  (write-text (scratch-file name) text))

(defun layer-read-back (file)
  "The patch rows FILE holds, read the way a boot reads them."
  (load-optional-patches "test" file))

(test writing-an-enablement-changes-the-last-row-that-decides
  (let* ((file (layer "last.lisp"
                      "((:id \"tool\" :config (:value 1))
                        (:id \"tool\" :disabled nil))")))
    (is (eq t (write-plugin-enabled file "tool" "package" nil)))
    (is (equal '((:id "tool" :config (:value 1)) (:id "tool" :disabled t))
               (layer-read-back file)))
    ;; a later override is the one that decides, so it is the one that changes
    (is (eq t (write-plugin-enabled file "tool" "package" t)))
    (is (equal '((:id "tool" :config (:value 1)) (:id "tool" :disabled nil))
               (layer-read-back file)))))

(test writing-what-the-layer-already-says-touches-nothing
  (let* ((file (layer "idempotent.lisp" "((:id \"tool\" :disabled t))"))
         (before (read-text file)))
    (is (null (write-plugin-enabled file "tool" "package" nil)))
    ;; the file is not rewritten at all, so even its formatting is unchanged
    (is (equal before (read-text file)))
    (is (eq t (write-plugin-enabled file "tool" "package" t)))))

(test a-missing-layer-is-created-with-one-row
  (let ((file (scratch-file "missing.lisp")))
    (is (null (probe-file file)))
    (is (eq t (write-plugin-enabled file "tool" "package" nil)))
    (is (equal '((:id "tool" :disabled t)) (layer-read-back file)))
    ;; and it is private, because a layer may carry an expression over a secret
    (is (= #o600 (file-mode file)))))

(test an-insertion-is-never-the-row-that-decides
  ;; an insertion's rows are the bundle's own, so switching the entry on has to
  ;; append a row rather than write into one of them
  (let ((file (layer "insert.lisp"
                     "((:insert ((:id \"tool\" :name \"package\"))))")))
    (is (eq t (write-plugin-enabled file "tool" "package" t)))
    (is (equal '((:insert ((:id "tool" :name "package"))) (:id "tool" :disabled nil))
               (layer-read-back file)))))

(test a-row-asserting-another-name-is-left-alone
  (let ((file (layer "other-name.lisp"
                     "((:id \"tool\" :name \"another-package\" :disabled nil))")))
    (is (eq t (write-plugin-enabled file "tool" "package" nil)))
    (is (equal '((:id "tool" :name "another-package" :disabled nil)
                 (:id "tool" :disabled t))
               (layer-read-back file)))
    ;; the row just appended is now the one that decides
    (is (null (write-plugin-enabled file "tool" "package" nil)))
    (is (eq t (write-plugin-enabled file "tool" "package" t)))))

(test the-last-matching-named-override-decides
  (let* ((file (layer "named.lisp"
                      "((:id \"tool\" :disabled t)
                        (:id \"tool\" :name \"package\" :config (:value (:expr (env \"X\"))) :disabled t)
                        (:id \"tool\" :name \"another-package\" :disabled t))"))
         (text (read-text file)))
    (is (eq t (write-plugin-enabled file "tool" "package" t)))
    (let ((rows (layer-read-back file)))
      (is (= 3 (length rows)))
      (is (equal '(:id "tool" :disabled t) (first rows)))
      (is (eq nil (getf (second rows) :disabled)))
      (is (equal '(:id "tool" :name "another-package" :disabled t) (third rows)))
      ;; the expression and the rest of that row survived the rewrite, and the
      ;; form's name is still the configuration scope's own symbol rather than
      ;; one the test package happens to hold
      (is (equal (list :expr (list 'cordis-loader/config:env "X"))
                 (getf (getf (second rows) :config) :value))))
    (is (null (write-plugin-enabled file "tool" "package" t)))
    (is (eq t (write-plugin-enabled file "tool" "package" nil)))
    (is (= 3 (length (layer-read-back file))))
    ;; the rows the layer did not have to change kept their own enablement
    (is (eq t (getf (third (layer-read-back file)) :disabled)))
    (is (not (equal text (read-text file))))))

(test a-layer-that-is-not-a-patch-list-is-refused-and-left-alone
  ;; a bare number, a list of rows holding a non-row, and text that does not read
  (dolist (case (list (cons "shape-number.lisp" "42")
                      (cons "shape-row.lisp" "((:id \"tool\") 42)")
                      (cons "shape-parse.lisp" "((:id")))
    (let* ((file (layer (car case) (cdr case)))
           (before (read-text file)))
      (signals error (write-plugin-enabled file "tool" "package" t))
      (is (equal before (read-text file))))))

(test a-layer-that-cannot-be-read-is-refused
  ;; a directory where the layer should be: the write must not replace it
  (let ((file (scratch-file "a-directory.lisp")))
    (ensure-directories-exist (uiop:ensure-directory-pathname file))
    (signals error (write-plugin-enabled file "tool" "package" t))
    (is (uiop:directory-exists-p file))))
