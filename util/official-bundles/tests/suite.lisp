;;;; official-bundles.lisp --- the official on-demand bundle catalog

(in-package #:eikonal.harness.util.official-bundles/tests)

(def-suite official-bundles-suite
  :description "The official on-demand bundle catalog.")

(in-suite official-bundles-suite)

(test the-official-catalog-covers-every-on-demand-bundle
  (is (equal 2 (length +on-demand-bundles+)))
  ;; Every offered bundle has an entry, and every entry is offered.
  (is (equal (sort (copy-list +on-demand-bundles+) #'string<)
             (sort (mapcar (lambda (entry) (getf entry :package-name))
                           (official-bundle-catalog))
                   #'string<)))
  (is (official-bundle-p "@deepseek-ai/dsh-subagent-claude-code"))
  (is (official-bundle-p "@deepseek-ai/dsh-subagent-codex"))
  (is (not (official-bundle-p "@deepseek-ai/dsh-not-a-bundle")))
  (is (null (official-bundle-entry "@deepseek-ai/dsh-not-a-bundle"))))

(test a-catalog-entry-carries-localized-text-and-an-icon
  (let* ((entry (official-bundle-entry "@deepseek-ai/dsh-subagent-claude-code"))
         (meta (getf entry :meta)))
    (is (equal "Claude Code subagent" (getf (getf meta :title) :en)))
    (is (equal "Claude Code 子智能体" (getf (getf meta :title) :zh)))
    (is (stringp (getf (getf meta :description) :en)))
    ;; The icon is self-contained, with no provider code behind it.
    (is (equal 0 (search "data:image/svg+xml;base64," (getf meta :icon))))
    (is (> (length (getf meta :icon)) 100)))
  ;; The catalog is answered fresh, so a caller cannot mutate the constant.
  (let ((catalog (official-bundle-catalog)))
    (setf (getf (getf (first catalog) :meta) :title) '(:en "changed"))
    (is (equal "Codex subagent"
               (getf (getf (getf (second (official-bundle-catalog)) :meta) :title) :en)))
    (is (equal "Claude Code subagent"
               (getf (getf (getf (first (official-bundle-catalog)) :meta) :title) :en))))
)

(eikonal.harness.util.test-support:define-test-runner
    run-tests official-bundles-suite "Harness official bundle catalog port")
