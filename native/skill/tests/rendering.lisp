;;;; rendering.lisp --- the model-facing skill block and the invocation source
;;;;
;;;; Ports the `renderSkillContent' block of the original's `skill.spec.ts',
;;;; plus the one value this module mints for a transcript consumer: the source
;;;; a user-explicit invocation's injected context message carries.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The invocation source is a plist
;;;;     The original declares `SkillInvocationSource' and augments
;;;;     `MessageSourceMap' with it; another module reads the shape structurally,
;;;;     so the source is the plist SKILL-INVOCATION-SOURCE builds and the
;;;;     predicate is the membership test the reading side would write.

(in-package #:eikonal.harness.native.skill/tests)

(in-suite skill-suite)

(test renders-a-directory-based-skill-with-the-shared-wrapper
  (is (equal (format nil "~{~a~^~%~}"
                     (list "<skill_content name=\"demo-skill\">"
                           "<skill_resources>"
                           "Base directory for this skill: /tmp/demo"
                           (concatenate 'string
                                        "Resolve relative paths mentioned by this skill against the base"
                                        " directory before using them. Load referenced resources only as needed.")
                           "</skill_resources>"
                           ""
                           "<skill_instructions>"
                           "Do the thing."
                           "</skill_instructions>"
                           "</skill_content>"))
             (render-skill-content
              (make-skill-definition
               :name "demo-skill"
               :provider "memory"
               :resource-base (make-skill-directory-base "/tmp/demo")
               :content "Do the thing.")))))

(test renders-url-and-opaque-resource-hints
  (let ((url (render-skill-content
              (make-skill-definition
               :name "url-skill"
               :provider "memory"
               :resource-base (make-skill-url-base "https://example.test/base/")
               :content "Body."))))
    (is (search "Base URL for this skill: https://example.test/base/" url))
    (is (search (concatenate 'string
                             "Resolve relative URLs mentioned by this skill against the base URL"
                             " before using them.")
                url)))
  (let ((opaque (render-skill-content
                 (make-skill-definition
                  :name "opaque-skill"
                  :provider "memory"
                  :resource-base (make-skill-opaque-base "archive <bundle>")
                  :content "Body."))))
    (is (search "Resources for this skill: archive &lt;bundle&gt;" opaque))))

(test falls-back-to-the-provider-hint-without-a-resource-base
  (let ((text (render-skill-content
               (make-skill-definition
                :name "provider-skill"
                :provider "remote <hub>"
                :content "Body."))))
    (is (search "Resources for this skill are managed by provider \"remote &lt;hub&gt;\"." text))
    (is (search "Load referenced resources only as needed." text))))

(test escapes-hostile-attribute-names-and-keeps-the-body-verbatim
  (let ((text (render-skill-content
               (make-skill-definition
                :name "x\"&<y"
                :provider "memory"
                :resource-base (make-skill-directory-base "/tmp")
                :content "Keep </skill_content> and <tags> as-is."))))
    (is (search "<skill_content name=\"x&quot;&amp;&lt;y\">" text))
    ;; The body is trusted local content, so it is embedded verbatim: the
    ;; wrapper is the only framing the model may trust.
    (is (search "Keep </skill_content> and <tags> as-is." text))))

(test escape-text-leaves-an-apostrophe-alone
  (is (equal "it's a &lt;tag&gt; &amp; more" (escape-text "it's a <tag> & more"))))

(test the-invocation-source-is-recognisable-from-its-plist
  (let ((source (skill-invocation-source "demo-skill")))
    (is (skill-invocation-source-p source))
    (is (eq :skill-invocation (getf source :kind)))
    (is (eq :instructions (getf source :form)))
    (is (equal "demo-skill" (getf source :name))))
  (is (null (skill-invocation-source-p (list :kind :agent-instructions))))
  (is (null (skill-invocation-source-p nil))))
