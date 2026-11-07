;;;; config.lisp --- the schema, the candidate filter, and the baseline identity

(in-package #:eikonal.harness.context.agent-instructions/tests)

(in-suite agent-instructions-suite)

(test the-schema-fills-every-declared-default
  (let ((resolved (validate-config (list :max-bytes 100))))
    (is (eql 100 (getf resolved :max-bytes)))
    (is (eql 1048576 (getf resolved :max-source-bytes)))
    (is (equalp (vector ".git") (getf resolved :project-root-markers)))
    (is (equalp (vector "AGENTS.md" "CLAUDE.md")
                (getf resolved :instruction-file-candidates)))
    (is (equalp (vector "AGENTS.local.md" "CLAUDE.local.md")
                (getf resolved :local-instruction-file-candidates)))))

(test resolve-config-defaults-the-source-cap-and-resolves-the-home
  (let ((resolved (eikonal.harness.context.agent-instructions:resolve-config (list :max-bytes 100 :dsh-home "/tmp/dsh-home"))))
    (is (eql 1048576 (getf resolved :max-source-bytes)))
    (is (string= "/tmp/dsh-home" (getf resolved :dsh-home)))))

(test the-candidate-filter-drops-reserved-and-nested-spellings
  (is (equalp (vector "AGENTS.md")
              (getf (resolve-discovery-config
                     (list :dsh-home "/tmp/dsh-home"
                           :instruction-file-candidates
                           (vector "" "." ".." ".claude/CLAUDE.md" "nested\\CLAUDE.md"
                                   "AGENTS.md")))
                    :instruction-file-candidates))))

(test the-baseline-identity-is-stable-and-tracks-the-candidates
  (let* ((base (eikonal.harness.context.agent-instructions:resolve-config (list :max-bytes 100 :dsh-home "/tmp/dsh-home")))
         (first (workspace-baseline-identity base "/repo/pkg" "/repo"))
         (again (workspace-baseline-identity base "/repo/pkg" "/repo"))
         (other (workspace-baseline-identity
                 (eikonal.harness.context.agent-instructions:resolve-config (list :max-bytes 100 :dsh-home "/tmp/dsh-home"
                                       :instruction-file-candidates (vector "AGENTS.md")))
                 "/repo/pkg" "/repo")))
    (is (string= first again))
    (is (not (string= first other)))))
