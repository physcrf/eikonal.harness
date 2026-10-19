;;;; suite.lisp --- extensions, registration, and routing

(in-package #:eikonal.harness.lsp.lsp/tests)

(def-suite lsp-suite :description "The LSP provider registry.")

(in-suite lsp-suite)

(defun provider (id &rest extensions)
  (make-lsp-provider :id id :extension-to-language extensions))

(defun error-code-of (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (lsp-error (condition) (setf caught (lsp-error-code condition))))
    caught))

;;; ---------------------------------------------------------------------------
;;; The extension key
;;;

(test the-final-extension-is-lowercase-and-leading-dot
  (is (equal ".ts" (final-extension "src/Foo.TS")))
  (is (equal ".ts" (final-extension "foo.d.ts")))
  ;; Both separators are honored.
  (is (equal ".rs" (final-extension "C:\\work\\main.rs")))
  ;; No extension and a leading-dot dotfile have none.
  (is (equal "" (final-extension "Makefile")))
  (is (equal "" (final-extension ".bashrc")))
  (is (equal "" (final-extension "dir.d/Makefile")))
  ;; A dot after the last separator is the extension even when the path has dots before it.
  (is (equal ".py" (final-extension "a.b.c.py"))))

(test extension-normalization-and-shape
  (is (equal ".ts" (normalize-extension "TS")))
  (is (equal ".ts" (normalize-extension ".ts")))
  (is (extension-shape-p ".ts"))
  ;; A multi-dot key is not a shape the registry accepts: only the final extension routes.
  (is (not (extension-shape-p ".d.ts")))
  ;; A dot alone, a separator, and a nested dot are not a usable extension.
  (is (not (extension-shape-p ".")))
  (is (not (extension-shape-p ".a/b")))
  (is (not (extension-shape-p ".a\\b"))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;;

(test a-provider-registers-its-extensions
  (let* ((registry (make-lsp-registry))
         (dispose (lsp-register-provider registry
                                         (provider "tsserver" '("ts" . "typescript")
                                                   '(".tsx" . "typescriptreact")))))
    (is (equal '("tsserver") (lsp-provider-ids registry)))
    (is (equal "typescript" (getf (lsp-route registry "a.ts") :language-id)))
    (is (equal "typescriptreact" (getf (lsp-route registry "a.tsx") :language-id)))
    ;; Disposal releases the id and every extension together.
    (funcall dispose)
    (is (null (lsp-provider-ids registry)))
    (is (null (lsp-route registry "a.ts")))))

(test an-invalid-provider-publishes-nothing
  (flet ((refused-p (prov)
           (let ((registry (make-lsp-registry)))
             (and (equal "LSP_INVALID_PROVIDER"
                         (error-code-of (lambda () (lsp-register-provider registry prov))))
                  ;; Nothing was committed.
                  (null (lsp-provider-ids registry))
                  (null (lsp-route registry "a.ts"))))))
    (is (refused-p (provider "" '("ts" . "typescript"))))
    (is (refused-p (provider "x")))
    (is (refused-p (provider "x" '("" . "typescript"))))
    (is (refused-p (provider "x" '(".a/b" . "typescript"))))
    (is (refused-p (provider "x" '(".ts" . "  "))))
    ;; The same extension twice, spelled differently, is one provider's duplicate.
    (is (refused-p (provider "x" '(".TS" . "typescript") '(".ts" . "javascript"))))))

(test conflicts-are-refused
  (let ((registry (make-lsp-registry)))
    ;; A second provider with the same id conflicts.
    (lsp-register-provider registry (provider "a" '(".ts" . "typescript")))
    (is (equal "LSP_CONFLICT"
               (error-code-of (lambda ()
                                (lsp-register-provider registry
                                                       (provider "a" '(".py" . "python")))))))
    ;; Another provider claiming an already-handled extension conflicts.
    (is (equal "LSP_CONFLICT"
               (error-code-of (lambda ()
                                (lsp-register-provider registry
                                                       (provider "b" '(".ts" . "typescript")))))))
    ;; The refused registration published nothing.
    (is (equal '("a") (lsp-provider-ids registry)))))

;;; ---------------------------------------------------------------------------
;;; Routing a query
;;;

(test a-query-uses-the-routes-language-id
  (let* ((registry (make-lsp-registry))
         (server (provider "tsserver" '(".ts" . "typescript"))))
    (lsp-register-provider registry server)
    (let ((route (lsp-query-route registry "src/a.ts")))
      ;; The route holds the provider itself, so a query cannot reach another one.
      (is (eq server (getf route :provider)))
      (is (equal "typescript" (getf route :language-id))))
    ;; An unhandled extension is unavailable, not a silent empty answer.
    (is (equal "LSP_UNAVAILABLE"
               (error-code-of (lambda () (lsp-query-route registry "a.py")))))))

(eikonal.harness.util.test-support:define-test-runner run-tests lsp-suite "Harness LSP registry Common Lisp port")
