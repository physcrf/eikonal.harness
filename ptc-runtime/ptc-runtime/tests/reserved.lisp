;;;; reserved.lisp --- the seam-owned portable identifier exclusions
;;;;
;;;; Port of tests/reserved.spec.ts.
;;;;
;;;; The service definition owns the exclusion sets so every backend enforces one
;;;; contract: a namespace list valid on one backend is valid on all.  These
;;;; assertions pin the shared membership backends import rather than re-declare.

(in-package #:eikonal.harness.ptc-runtime.ptc-runtime/tests)

(in-suite ptc-runtime-suite)

(test reserved-binding-globals-covers-each-backend-owned-slot
  (is (reserved-binding-global-p "console"))
  (is (reserved-binding-global-p "__dsh_main__"))
  (is (reserved-binding-global-p "__builtins__"))
  (is (reserved-binding-global-p "__name__"))
  (is (reserved-binding-global-p "__debug__"))
  (is (not (reserved-binding-global-p "tools"))))

(test reserved-error-members-covers-the-error-and-exception-protocol-members
  (dolist (name '("name" "message" "stack" "args" "with_traceback" "add_note"))
    (is (reserved-error-member-p name)))
  (is (not (reserved-error-member-p "code"))))

(test dunder-member-matches-dunder-form-names-only
  (is (dunder-member-p "__dict__"))
  (is (dunder-member-p "__init__"))
  (is (not (dunder-member-p "_private")))
  (is (not (dunder-member-p "name")))
  (is (not (dunder-member-p "__mid")))
  ;; `__' has an empty middle — not a real CPython dunder, so not matched.
  (is (not (dunder-member-p "__")))
  ;; `____' also has an empty middle between the two `__' pairs — not matched.
  (is (not (dunder-member-p "____")))
  ;; A single character between the pairs is the shortest real dunder form.
  (is (dunder-member-p "__x__")))

(test portable-reserved-words-is-the-union-of-ecmascript-and-python
  ;; ECMAScript-only keyword.
  (is (portable-reserved-word-p "function"))
  ;; Python-only keywords — refused here so the list stays portable.
  (is (portable-reserved-word-p "lambda"))
  (is (portable-reserved-word-p "nonlocal"))
  ;; Shared keyword.
  (is (portable-reserved-word-p "class"))
  ;; Ordinary identifier is not reserved.
  (is (not (portable-reserved-word-p "tools"))))
