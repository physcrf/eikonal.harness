;;;; official-bundles.lisp --- the official on-demand bundle catalog

(in-package #:eikonal.harness.util.official-bundles/tests)

(def-suite official-bundles-suite
  :description "The official on-demand bundle catalog.")

(in-suite official-bundles-suite)

(test the-official-catalog-covers-every-on-demand-bundle
  (is (equal 3 (length +on-demand-bundles+)))
  ;; Every offered bundle has an entry, and every entry is offered.
  (is (equal (sort (copy-list +on-demand-bundles+) #'string<)
             (sort (mapcar (lambda (entry) (getf entry :package-name))
                           (official-bundle-catalog))
                   #'string<)))
  (is (official-bundle-p "@deepseek-ai/dsh-subagent-claude-code"))
  (is (official-bundle-p "@deepseek-ai/dsh-subagent-codex"))
  (is (official-bundle-p "@deepseek-ai/dsh-cua-bundle"))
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

(test the-profile-tables-live-with-the-catalog
  ;; The tables moved out of BOOT/APP-BOOT in the 0.2.1-rc.3 alignment: the
  ;; installation owns them, and the boot glue only consumes them.
  (is (equal '("@deepseek-ai/dsh-base") +default-profile-bundles+))
  (is (equal '("@deepseek-ai/dsh-base" "@deepseek-ai/dsh-web-app")
             (cdr (assoc "web" +profile-templates+ :test #'string=))))
  (is (equal '("@deepseek-ai/dsh-sdk-minimal")
             (cdr (assoc "sdk-minimal" +profile-templates+ :test #'string=))))
  (is (member "@deepseek-ai/dsh-experimental-agent-team-profile"
              +optional-bundles+ :test #'equal)))

(test platform-metadata-decides-admission-and-default-listing
  ;; The cua bundle only runs on macOS and is hidden by default.
  (is (equal '("darwin") (official-bundle-platforms "@deepseek-ai/dsh-cua-bundle")))
  (is (official-bundle-platform-supported-p "@deepseek-ai/dsh-cua-bundle" "darwin"))
  (is (not (official-bundle-platform-supported-p "@deepseek-ai/dsh-cua-bundle" "linux")))
  (is (null (official-bundle-listed-by-default "@deepseek-ai/dsh-cua-bundle" "darwin")))
  (is (null (official-bundle-listed-by-default "@deepseek-ai/dsh-cua-bundle" "linux")))
  ;; A bundle without a declaration runs everywhere and is listed by default.
  (is (null (official-bundle-platforms "@deepseek-ai/dsh-subagent-codex")))
  (is (official-bundle-platform-supported-p "@deepseek-ai/dsh-subagent-codex" "linux"))
  (is (eq t (official-bundle-listed-by-default "@deepseek-ai/dsh-subagent-codex" "linux")))
  ;; An unknown name carries no metadata.
  (is (null (official-bundle-platforms "@deepseek-ai/dsh-not-a-bundle"))))
