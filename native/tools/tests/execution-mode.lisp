;;;; execution-mode.lisp --- fail-closed per-call classification
;;;;
;;;; One test per upstream `it' in `execution-mode.spec.ts' that has a counterpart
;;;; here.  The last case of that spec is type-level — it pins the shape of the
;;;; `ToolExecutionMode' union with `expectTypeOf' — and this port has no
;;;; compile-time types, so it is not portable; the union's shape is pinned by the
;;;; plist every case below reads instead.

(in-package #:eikonal.harness.native.tools/tests)

(in-suite tools-suite)

(defun classify (ctx name &key (arguments +empty-object+))
  "The scheduling mode CTX's registry resolves for one call to NAME."
  (tool-runtime-execution-mode (registry-of ctx)
                               (list :name name :arguments arguments)))

(test classifies-a-call-parallel-only-for-an-explicit-true-classifier
  (let ((ctx (mounted)))
    (tool-runtime-register
     (registry-of ctx) ctx
     (content-tool "safe" (vector) :is-concurrency-safe (lambda (args) (declare (ignore args)) t)))
    (is (equal '(:kind :parallel) (classify ctx "safe")))))

(test defaults-to-exclusive-for-a-tool-with-no-classifier-declaration
  (let ((ctx (mounted)))
    (tool-runtime-register (registry-of ctx) ctx (content-tool "plain" (vector)))
    (is (equal '(:kind :exclusive) (classify ctx "plain")))))

(test returns-exclusive-for-an-unknown-tool
  (let ((ctx (mounted)))
    (is (equal '(:kind :exclusive) (classify ctx "nonexistent")))))

(test returns-exclusive-when-the-classifier-refuses-these-arguments
  (let ((ctx (mounted)))
    (tool-runtime-register
     (registry-of ctx) ctx
     (content-tool "rw" (vector)
                   :parameters (list "mode" (list "type" "string" "required" t))
                   :is-concurrency-safe (lambda (args)
                                          (equal "read" (json-object-field args "mode")))))
    (is (equal '(:kind :parallel) (classify ctx "rw" :arguments (list "mode" "read"))))
    (is (equal '(:kind :exclusive) (classify ctx "rw" :arguments (list "mode" "write"))))))

(test classifies-invalid-define-tool-arguments-as-exclusive-without-signalling
  ;; DEFINE-TOOL validates the arguments before the classifier runs, so a
  ;; classifier that would answer T for anything never sees a malformed call.
  (let ((ctx (mounted)))
    (tool-runtime-register
     (registry-of ctx) ctx
     (content-tool "needs-mode" (vector)
                   :parameters (list "mode" (list "type" "string" "required" t))
                   :is-concurrency-safe (lambda (args) (declare (ignore args)) t)))
    (is (equal '(:kind :exclusive) (classify ctx "needs-mode")))))

(test treats-a-throwing-raw-classifier-as-exclusive
  (let ((ctx (mounted)))
    (tool-runtime-register
     (registry-of ctx) ctx
     (raw-tool "thrower"
               :is-concurrency-safe (lambda (args) (declare (ignore args)) (error "boom"))))
    (is (equal '(:kind :exclusive) (classify ctx "thrower")))))

(test treats-a-truthy-non-boolean-raw-result-as-exclusive
  (let ((ctx (mounted)))
    (tool-runtime-register
     (registry-of ctx) ctx
     (raw-tool "truthy" :is-concurrency-safe (lambda (args) (declare (ignore args)) "yes")))
    (is (equal '(:kind :exclusive) (classify ctx "truthy")))))

(test passes-parsed-arguments-directly-to-a-raw-definition
  ;; A raw definition has no DEFINE-TOOL wrapper, so what the classifier sees is
  ;; the caller's argument value itself.
  (let ((ctx (mounted))
        (seen nil))
    (tool-runtime-register
     (registry-of ctx) ctx
     (raw-tool "raw-safe"
               :is-concurrency-safe (lambda (args) (setf seen args) t)))
    (is (equal '(:kind :parallel)
               (classify ctx "raw-safe" :arguments (list "anything" 1))))
    (is (equal (list "anything" 1) seen))))

(test the-classifier-never-reaches-the-model-facing-projection
  (let ((ctx (mounted)))
    (tool-runtime-register
     (registry-of ctx) ctx
     (content-tool "safe" (vector)
                   :parameters (list "x" (list "type" "string" "required" t))
                   :is-concurrency-safe (lambda (args) (declare (ignore args)) t)))
    (let ((schema (aref (tool-runtime-schemas (registry-of ctx)) 0)))
      (is (equal '(:name :description :parameters) (plist-keys schema)))
      (is (null (getf schema :is-concurrency-safe))))))
