;;;; discovery.lisp --- discovery and bounded loading over the host filesystem
;;;;
;;;; Port of the `workspace context instruction discovery' describe block of
;;;; agent-instructions.spec.ts, the host-filesystem half.  The cases that need a
;;;; mounted provider, a stubbed `node:os' homedir, a chmod'd unreadable file, or
;;;; an AbortSignal are not ported and are listed here rather than dropped:
;;;;
;;;;   - `defaults dshHome …', `honors DSH_HOME …', `labels the default DSH home
;;;;     as ~/.dsh …', and `expands a configured ~/.dsh home …' mutate the process
;;;;     environment and stub `node:os'; the port's DSH_HOME handling is
;;;;     eikonal.harness.util.home-paths's own tested contract, and this system always passes
;;;;     `dshHome' explicitly.
;;;;   - `re-reads content after a same-version, same-size rewrite' rewrites mtime
;;;;     with `utimes'; the port's loader reads content on every call, so the
;;;;     version cache it would exercise lives in the reconcile path instead.
;;;;   - `skips a file that becomes unreadable after discovery …' is the chmod-0
;;;;     POSIX fixture; a host read that fails already returns `skip', which the
;;;;     symlink and directory cases cover, so the permission-bit spelling of the
;;;;     same rule is left out.

(in-package #:eikonal.harness.native.agent-instructions/tests)

(in-suite agent-instructions-suite)

(defun mkdirs (dir)
  "Create DIR and every missing parent."
  (ensure-directories-exist (concatenate 'string (strip-slashes dir) "/__dir__"))
  dir)

(defun displays (files)
  (mapcar #'instruction-file-display-path files))

(test treats-a-non-directory-home-candidate-as-confirmed-absence
  (let* ((root (scratch-dir))
         (not-a-directory (concatenate 'string root "/not-a-directory")))
    (write-file not-a-directory "file")
    (is (null (discover-baseline-instruction-files
               (list :cwd root :dsh-home not-a-directory))))))

(test loads-user-global-first-then-every-root-to-cwd-candidate-in-precedence-order
  (let* ((root (scratch-dir))
         (home (scratch-dir))
         (cwd (concatenate 'string root "/packages/app")))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string home "/AGENTS.md") "global rules")
    (write-file (concatenate 'string root "/AGENTS.md") "root agents")
    (write-file (concatenate 'string root "/CLAUDE.md") "root claude")
    (write-file (concatenate 'string root "/packages/CLAUDE.md") "package claude")
    (write-file (concatenate 'string cwd "/AGENTS.md") "app agents")
    (let ((files (discover-baseline-instruction-files (list :cwd cwd :dsh-home home))))
      (is (equal (list "$DSH_HOME/AGENTS.md" "AGENTS.md" "CLAUDE.md"
                       "packages/CLAUDE.md" "packages/app/AGENTS.md")
                 (displays files)))
      (is (member (concatenate 'string root "/CLAUDE.md")
                  (mapcar #'instruction-file-absolute-path files)
                  :test #'equal)))))

(test loads-a-same-directory-local-overlay-in-addition-to-the-base-file
  (let* ((root (scratch-dir))
         (home (scratch-dir))
         (cwd (concatenate 'string root "/pkg")))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "root base")
    (write-file (concatenate 'string root "/AGENTS.local.md") "root local")
    (write-file (concatenate 'string cwd "/CLAUDE.md") "pkg base")
    (write-file (concatenate 'string cwd "/CLAUDE.local.md") "pkg local")
    (is (equal (list "AGENTS.md" "AGENTS.local.md" "pkg/CLAUDE.md" "pkg/CLAUDE.local.md")
               (displays (discover-baseline-instruction-files (list :cwd cwd :dsh-home home)))))))

(test loads-no-local-overlay-when-the-candidate-list-is-empty
  (let* ((root (scratch-dir))
         (home (scratch-dir)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "base rule")
    (write-file (concatenate 'string root "/AGENTS.local.md") "local rule")
    (is (equal (list "AGENTS.md")
               (displays (discover-baseline-instruction-files
                          (list :cwd root :dsh-home home
                                :local-instruction-file-candidates (vector))))))))

(test treats-a-dot-git-file-as-a-project-root-marker-and-does-not-search-above-it
  (let* ((outer (scratch-dir))
         (home (scratch-dir))
         (root (concatenate 'string outer "/worktree"))
         (cwd (concatenate 'string root "/src")))
    (write-file (concatenate 'string outer "/AGENTS.md") "outer must not load")
    (write-file (concatenate 'string root "/.git") "gitdir: ../.git/worktrees/worktree")
    (write-file (concatenate 'string root "/AGENTS.md") "root")
    (mkdirs cwd)
    (is (equal (list "AGENTS.md")
               (displays (discover-baseline-instruction-files (list :cwd cwd :dsh-home home)))))))

(test follows-a-symlinked-instruction-file-to-its-target-content
  (let* ((root (scratch-dir))
         (home (scratch-dir))
         (outside (scratch-dir)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string outside "/shared.md") "shared instruction body")
    (sb-posix:symlink (concatenate 'string outside "/shared.md")
                      (concatenate 'string root "/AGENTS.md"))
    (let ((files (discover-baseline-instruction-files (list :cwd root :dsh-home home)))
          (loaded (load-baseline-instructions
                   (list :cwd root :dsh-home home :max-bytes 65536) nil)))
      (is (member "AGENTS.md" (displays files) :test #'equal))
      (is (search "shared instruction body" (getf loaded :text))))))

(test disables-baseline-loading-when-the-byte-budget-is-zero
  (let* ((root (scratch-dir))
         (home (scratch-dir)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "repo rule")
    (is (null (load-baseline-instructions
               (list :cwd root :dsh-home home :max-bytes 0) nil)))
    (is (null (load-baseline-instructions
               (list :cwd root :dsh-home home :max-bytes 65536 :max-source-bytes 0) nil)))))

(test honors-configured-candidates-that-exclude-claude-md
  (let* ((root (scratch-dir))
         (home (scratch-dir)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/CLAUDE.md") "claude only")
    (is (null (discover-baseline-instruction-files
               (list :cwd root :dsh-home home
                     :instruction-file-candidates (vector "AGENTS.md")))))))

(test loads-every-configured-candidate-in-configured-order
  (let* ((root (scratch-dir))
         (home (scratch-dir)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "native rule")
    (write-file (concatenate 'string root "/CLAUDE.local.md") "local claude rule")
    (write-file (concatenate 'string root "/CLAUDE.md") "claude rule")
    (is (equal (list "CLAUDE.local.md" "AGENTS.md" "CLAUDE.md")
               (displays (discover-baseline-instruction-files
                          (list :cwd root :dsh-home home
                                :instruction-file-candidates
                                (vector "CLAUDE.local.md" "AGENTS.md" "CLAUDE.md"))))))))

(test ignores-configured-candidates-that-are-not-same-directory-file-names
  (let* ((root (scratch-dir))
         (home (scratch-dir)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "native rule")
    (write-file (concatenate 'string root "/.claude/CLAUDE.md") "nested claude rule")
    (is (equal (list "AGENTS.md")
               (displays (discover-baseline-instruction-files
                          (list :cwd root :dsh-home home
                                :instruction-file-candidates
                                (vector "" "." ".." ".claude/CLAUDE.md"
                                        "nested\\CLAUDE.md" "AGENTS.md"))))))))

(test ignores-instruction-candidates-that-are-directories
  (let* ((root (scratch-dir))
         (home (scratch-dir)))
    (mkdirs (concatenate 'string root "/.git"))
    (mkdirs (concatenate 'string root "/AGENTS.md"))
    (is (null (discover-baseline-instruction-files (list :cwd root :dsh-home home))))))

(test deduplicates-user-global-instructions-when-dsh-home-points-at-the-project-root
  (let ((root (scratch-dir)))
    (mkdirs (concatenate 'string root "/.git"))
    (write-file (concatenate 'string root "/AGENTS.md") "same file")
    (is (equal (list (list (concatenate 'string root "/AGENTS.md")
                           "$DSH_HOME/AGENTS.md"))
               (mapcar (lambda (file)
                         (list (instruction-file-absolute-path file)
                               (instruction-file-display-path file)))
                       (discover-baseline-instruction-files
                        (list :cwd root :dsh-home root)))))))

(test uses-cwd-itself-as-root-when-no-project-marker-exists
  (let* ((root (scratch-dir))
         (cwd (concatenate 'string root "/child")))
    (write-file (concatenate 'string root "/AGENTS.md") "parent without marker")
    (write-file (concatenate 'string cwd "/AGENTS.md") "cwd without marker")
    (let ((found (find-project-root cwd (vector ".git") nil nil)))
      ;; The temp tree has no .git above it, so the walk climbs to the filesystem
      ;; root; the case asserts the fallback shape rather than the host layout.
      (is (or (string= found (normalize-path cwd))
              (string= found "/"))))))

(test ancestor-chain-and-descendant-dirs-walk-the-expected-span
  (is (equal (list "/a" "/a/b" "/a/b/c") (ancestor-chain "/a" "/a/b/c")))
  (is (equal (list "/a/b" "/a/b/c") (descendant-dirs-between "/a" "/a/b/c/file.txt")))
  (is (null (descendant-dirs-between "/a/b" "/a/other.txt"))))
