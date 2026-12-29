;;;; config.lisp --- the schema, the candidate filter, and the baseline identity

(in-package #:eikonal.harness.native.agent-instructions/tests)

(in-suite agent-instructions-suite)

(test the-defconfig-fills-every-declared-default
  (let ((config (make-agent-instructions-config (list :max-bytes 100))))
    (is (eql 100 (agent-instructions-config-max-bytes config)))
    (is (eql 1048576 (agent-instructions-config-max-source-bytes config)))
    (is (equalp (vector ".git")
                (agent-instructions-config-project-root-markers config)))
    (is (equalp (vector "AGENTS.md" "CLAUDE.md")
                (agent-instructions-config-instruction-file-candidates config)))
    (is (equalp (vector "AGENTS.local.md" "CLAUDE.local.md")
                (agent-instructions-config-local-instruction-file-candidates
                 config)))))

(test resolve-config-defaults-the-source-cap-and-resolves-the-home
  (let ((resolved (eikonal.harness.native.agent-instructions:resolve-config (list :max-bytes 100 :dsh-home "/tmp/dsh-home"))))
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
  (let* ((base (eikonal.harness.native.agent-instructions:resolve-config (list :max-bytes 100 :dsh-home "/tmp/dsh-home")))
         (first (workspace-baseline-identity base "/repo/pkg" "/repo"))
         (again (workspace-baseline-identity base "/repo/pkg" "/repo"))
         (other (workspace-baseline-identity
                 (eikonal.harness.native.agent-instructions:resolve-config (list :max-bytes 100 :dsh-home "/tmp/dsh-home"
                                       :instruction-file-candidates (vector "AGENTS.md")))
                 "/repo/pkg" "/repo")))
    (is (string= first again))
    (is (not (string= first other)))))
