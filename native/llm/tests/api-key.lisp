;;;; api-key.lisp --- judging a supplied credential

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(test accepts-a-printable-ascii-key-unchanged
  (is (same (list :ok t :value "sk-0123456789abcdef")
             (normalize-api-key "sk-0123456789abcdef"))))

(test trims-surrounding-whitespace-before-judging
  (is (same (list :ok t :value "sk-abc")
             (normalize-api-key (format nil "  sk-abc~C~%" #\Tab)))))

(test rejects-a-blank-key-as-empty
  (dolist (raw (list "" "   " (format nil "~C" #\Tab) (string (code-char #xa0))))
    (is (same (list :ok nil :reason :empty) (normalize-api-key raw)) raw)))

(test rejects-characters-no-header-can-carry
  (dolist (raw (list (format nil "sk-~Cabc" (code-char #x1f600))
                     "sk-你好"
                     "sk-abc，"
                     "sk-abc def"
                     (format nil "sk-abc~C" (code-char 1))
                     "sk-café"))
    (is (same (list :ok nil :reason :illegal-characters) (normalize-api-key raw)) raw)))

(test accepts-the-printable-ascii-boundary-characters
  (is (same (list :ok t :value "!~") (normalize-api-key "!~"))))
