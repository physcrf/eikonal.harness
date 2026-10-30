;;;; suite.lisp --- the worktree creation facts

(in-package #:eikonal.harness.experimental.worktree/tests)

(def-suite worktree-suite :description "The worktree service's creation facts.")

(in-suite worktree-suite)

(test a-relative-path-has-no-dot-segments-or-selectors
  (is (relative-path-p ".agents/worktrees"))
  (is (relative-path-p "worktree-abc"))
  (is (not (relative-path-p "")))
  (is (not (relative-path-p "a/../b")))
  (is (not (relative-path-p "./a")))
  (is (not (relative-path-p "a//b")))
  (is (not (relative-path-p "C:pool")))
  (is (not (relative-path-p "a\\b"))))

(test config-validation-applies-the-documented-defaults
  (let ((config (resolve-worktree-config '())))
    (is (equal ".agents/worktrees" (worktree-config-directory config)))
    (is (equal "dsh-" (worktree-config-name-prefix config))))
  ;; A directory with a dot segment, a prefix starting with a dash, an empty
  ;; executable, and an out-of-range limit are all refused.
  (signals worktree-error (resolve-worktree-config (list :directory "../pool")))
  (signals worktree-error (resolve-worktree-config (list :name-prefix "-bad")))
  (signals worktree-error (resolve-worktree-config (list :git-command " ")))
  (signals worktree-error (resolve-worktree-config (list :timeout-ms 0)))
  (signals worktree-error (resolve-worktree-config (list :max-output-bytes 0))))

(test a-spec-generates-a-prefixed-branch-and-defaults-to-head
  (let* ((config (resolve-worktree-config '()))
         (spec (resolve-worktree-spec config '())))
    ;; No Session id: the prefix and eight random hexadecimal digits.
    (is (equal 0 (search "dsh-" (worktree-spec-branch spec))))
    (is (= 12 (length (worktree-spec-branch spec))))
    (is (equal "HEAD" (worktree-spec-revision spec))))
  ;; A stated name and revision are used as given.
  (let ((spec (resolve-worktree-spec (resolve-worktree-config '())
                                     (list :name "feature/x" :from "abc123"))))
    (is (equal "feature/x" (worktree-spec-branch spec)))
    (is (equal "abc123" (worktree-spec-revision spec))))
  ;; A dash-leading name and an empty revision are refused.
  (signals worktree-error (resolve-worktree-spec (resolve-worktree-config '())
                                                 (list :name "-bad")))
  (signals worktree-error (resolve-worktree-spec (resolve-worktree-config '())
                                                 (list :from ""))))

(test a-generated-name-leads-back-to-the-session
  ;; 0.2.1-rc.3 shortened the generated name: the prefix, the first eight
  ;; hexadecimal digits of the first UUID in the Session id, a hyphen, and four
  ;; random hexadecimal digits.
  (let ((name (generated-worktree-name
               "dsh-" "session-1234abcd-1234-4321-8765-0123456789ab")))
    (is (equal 0 (search "dsh-1234abcd-" name)))
    (is (= 17 (length name)))
    (is (every (lambda (char) (digit-char-p char 16)) (subseq name 13))))
  ;; A Session id without a UUID gets eight random hexadecimal digits instead.
  (let ((name (generated-worktree-name "dsh-" "plain-session")))
    (is (equal 0 (search "dsh-" name)))
    (is (= 12 (length name)))
    (is (every (lambda (char) (digit-char-p char 16)) (subseq name 4))))
  ;; The spec resolver passes its Session id through to the generator.
  (let ((spec (resolve-worktree-spec
               (resolve-worktree-config '()) '()
               :session-id "s-1234abcd-1234-4321-8765-0123456789ab")))
    (is (equal 0 (search "dsh-1234abcd-" (worktree-spec-branch spec))))))


(test every-git-invocation-disables-hooks-and-the-fsmonitor
  (let* ((config (resolve-worktree-config '()))
         (argv (git-invocation config '("rev-parse" "--show-toplevel"))))
    (is (equal '("git" "-c" "core.hooksPath=/dev/null" "-c" "core.fsmonitor=false"
                 "rev-parse" "--show-toplevel")
               argv)))
  ;; A work-tree command adds the selector before its own arguments.
  (let* ((config (resolve-worktree-config '()))
         (argv (git-invocation config '("reset" "--hard") :work-tree "/checkout")))
    (is (equal '("git" "-c" "core.hooksPath=/dev/null" "-c" "core.fsmonitor=false"
                 "--work-tree" "/checkout" "reset" "--hard")
               argv)))
  ;; The custom executable is honored.
  (let* ((config (resolve-worktree-config (list :git-command "/usr/bin/git")))
         (argv (git-invocation config '("status"))))
    (is (equal "/usr/bin/git" (first argv)))))

(test inherited-git-selectors-are-listed-for-clearing
  (is (member "GIT_DIR" +git-selector-variables+ :test #'equal))
  (is (member "GIT_CONFIG_COUNT" +git-selector-variables+ :test #'equal))
  (is (member "GIT_REPLACE_REF_BASE" +git-selector-variables+ :test #'equal))
  (is (= 15 (length +git-selector-variables+))))

(test filter-drivers-are-read-from-the-nul-separated-key-list
  (is (equal '("lfs")
             (git-filter-drivers (format nil "filter.lfs.clean~C" (code-char 0)))))
  ;; Without the NUL the whole text is one key, which still names its driver.
  (is (equal '("lfs") (git-filter-drivers "filter.lfs.smudge")))
  ;; A key that is not one of the four attributes contributes nothing.
  (is (null (git-filter-drivers "filter.lfs.other")))
  ;; Duplicate drivers appear once.
  (let ((text (format nil "filter.lfs.clean~Cfilter.lfs.smudge~C"
                     (code-char 0) (code-char 0))))
    (is (equal '("lfs") (git-filter-drivers text)))))

(test filter-overrides-clear-every-attribute-of-every-driver
  (let ((overrides (filter-driver-overrides '("lfs"))))
    ;; The overrides are a string-keyed object, so members are read by name.
    (is (equal "4" (json-object-field overrides "GIT_CONFIG_COUNT")))
    (is (equal "filter.lfs.clean" (json-object-field overrides "GIT_CONFIG_KEY_0")))
    (is (equal "" (json-object-field overrides "GIT_CONFIG_VALUE_0")))
    (is (equal "filter.lfs.required" (json-object-field overrides "GIT_CONFIG_KEY_3")))
    (is (equal "false" (json-object-field overrides "GIT_CONFIG_VALUE_3"))))
  ;; No drivers means the count is zero and no pairs ride.
  (is (equal '("GIT_CONFIG_COUNT" "0") (filter-driver-overrides '()))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests worktree-suite "Harness worktree Common Lisp port")
