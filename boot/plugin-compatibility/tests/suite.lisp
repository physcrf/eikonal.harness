;;;; suite.lisp --- versions, ranges, and manifest admission

(in-package #:eikonal.harness.boot.plugin-compatibility/tests)

(def-suite plugin-compatibility-suite :description "Plugin dsh-requirement admission.")

(in-suite plugin-compatibility-suite)

(test versions-parse-with-prereleases-and-build-metadata
  (let ((version (parse-version "v1.2.3-rc.1+build.5")))
    (is (= 1 (getf version :major)))
    (is (= 2 (getf version :minor)))
    (is (= 3 (getf version :patch)))
    (is (equal "rc.1" (getf version :prerelease))))
  (is (null (parse-version "1.2")))
  (is (null (parse-version "01.2.3")))
  (is (null (parse-version "one"))))

(test prereleases-sort-below-their-release
  (is (version< (parse-version "1.2.3-rc.1") (parse-version "1.2.3")))
  (is (version< (parse-version "1.2.3-alpha") (parse-version "1.2.3-beta")))
  (is (version< (parse-version "1.2.3-alpha.1") (parse-version "1.2.3-alpha.2")))
  (is (version< (parse-version "1.2.3-alpha.1") (parse-version "1.2.3-alpha.10")))
  (is (version< (parse-version "1.2.3-2") (parse-version "1.2.3-10")))
  (is (version= (parse-version "1.2.3+build") (parse-version "1.2.3"))))

(test comparators-decide-the-common-ranges
  (is (satisfies-range "1.2.3" "1.2.3"))
  (is (satisfies-range "1.2.3" "=1.2.3"))
  (is (satisfies-range "1.3.0" ">1.2.3"))
  (is (not (satisfies-range "1.2.3" ">1.2.3")))
  (is (satisfies-range "1.2.3" ">=1.2.3"))
  (is (satisfies-range "1.2.2" "<1.2.3"))
  (is (satisfies-range "1.2.3" "<=1.2.3")))

(test caret-and-tilde-ranges-follow-their-rules
  ;; ^ allows changes that do not modify the left-most non-zero digit.
  (is (satisfies-range "1.5.0" "^1.2.3"))
  (is (not (satisfies-range "2.0.0" "^1.2.3")))
  ;; Below 1.0.0 the caret pins the minor: ^0.4.1 is < 0.5.0.
  (is (satisfies-range "0.4.9" "^0.4.1"))
  (is (not (satisfies-range "0.5.0" "^0.4.1")))
  ;; ^0.0.x pins the patch: only that exact version satisfies it.
  (is (satisfies-range "0.0.3" "^0.0.3"))
  (is (not (satisfies-range "0.0.4" "^0.0.3")))
  ;; ~ allows patch changes.
  (is (satisfies-range "1.2.9" "~1.2.3"))
  (is (not (satisfies-range "1.3.0" "~1.2.3"))))

(test alternatives-hyphen-ranges-and-wildcards
  (is (satisfies-range "2.0.0" "^1.0.0 || ^2.0.0"))
  (is (satisfies-range "1.5.0" "1.0.0 - 1.9.9"))
  (is (not (satisfies-range "2.0.0" "1.0.0 - 1.9.9")))
  (is (satisfies-range "1.2.3" "*"))
  (is (satisfies-range "1.9.9" "1.x"))
  (is (satisfies-range "1.2.9" "1.2.x"))
  (is (not (satisfies-range "1.3.0" "1.2.x"))))

(test prereleases-participate-in-ranges
  (is (satisfies-range "1.2.3-rc.1" ">=1.0.0"))
  (is (satisfies-range "1.2.3-rc.1" "^1.0.0"))
  (is (satisfies-range "1.2.3-rc.1" ">=1.2.3-rc.0")))

(test malformed-ranges-satisfy-nothing
  (is (null (satisfies-range "1.2.3" "not a range")))
  (is (null (satisfies-range "not a version" "1.0.0"))))

(defun manifest (&rest members)
  members)

(test an-engines-dsh-range-decides-alone
  ;; Satisfied: no issue.
  (is (null (evaluate-plugin-compatibility
             (manifest "name" "p" "version" "1.0.0"
                       "engines" (manifest "dsh" "^1.0.0")
                       "peerDependencies" (manifest "@deepseek-ai/dsh" "^99.0.0"))
             :runtime-version "1.5.0")))
  ;; Unmet: the engines range is reported and peers are ignored.
  (let ((issue (evaluate-plugin-compatibility
                (manifest "name" "p" "version" "1.0.0"
                          "engines" (manifest "dsh" "^2.0.0")
                          "peerDependencies" (manifest "@deepseek-ai/dsh" "*"))
                :runtime-version "1.5.0")))
    (is (equal "p" (plugin-compatibility-name issue)))
    (is (equal '(("engines.dsh" . "^2.0.0"))
               (plugin-compatibility-requirements issue)))
    (is (null (plugin-compatibility-exempted issue)))))

(test dsh-peers-decide-when-no-engines-range-exists
  (let ((issue (evaluate-plugin-compatibility
                (manifest "name" "p" "version" "1.0.0"
                          "peerDependencies" (manifest "@deepseek-ai/dsh" "^0.1.0"
                                                       "@deepseek-ai/dsh-tools" "workspace:^"
                                                       "left-pad" "^1.0.0"))
                :runtime-version "0.2.1")))
    ;; The workspace range refers to the runtime and matches; the plain range does not.
    (is (equal '(("@deepseek-ai/dsh" . "^0.1.0"))
               (plugin-compatibility-requirements issue))))
  (is (null (evaluate-plugin-compatibility
             (manifest "name" "p" "version" "1.0.0"
                       "peerDependencies" (manifest "@deepseek-ai/dsh" "workspace:^"))
             :runtime-version "0.2.1"))))

(test an-exact-version-exemption-marks-the-issue
  (let ((issue (evaluate-plugin-compatibility
                (manifest "name" "p" "version" "1.0.0" "engines" (manifest "dsh" "^9.0.0"))
                :exemptions '(("p@1.0.0" "0.2.1"))
                :runtime-version "0.2.1")))
    (is (not (null (plugin-compatibility-exempted issue)))))
  ;; Another runtime version is not exempted.
  (let ((issue (evaluate-plugin-compatibility
                (manifest "name" "p" "version" "1.0.0" "engines" (manifest "dsh" "^9.0.0"))
                :exemptions '(("p@1.0.0" "0.2.1"))
                :runtime-version "0.3.0")))
    (is (null (plugin-compatibility-exempted issue)))))

(test the-warning-names-the-plugin-requirements-and-exemption
  (let ((issue (evaluate-plugin-compatibility
                (manifest "name" "p" "version" "1.0.0" "engines" (manifest "dsh" "^9.0.0"))
                :runtime-version "0.2.1")))
    (let ((warning (plugin-compatibility-warning issue)))
      (is (search "Plugin p@1.0.0 is incompatible with dsh 0.2.1" warning))
      (is (search "engines.dsh" warning))
      (is (search "Exact-version exemption: not active." warning)))))

(test malformed-manifests-and-runtime-versions-are-refused
  (signals error (evaluate-plugin-compatibility nil :runtime-version "1.0.0"))
  (signals error (evaluate-plugin-compatibility (manifest) :runtime-version "one"))
  (signals error (evaluate-plugin-compatibility
                  (manifest "name" "p" "version" "1.0.0" "engines" (manifest "dsh" 3))
                  :runtime-version "1.0.0"))
  ;; A mismatch without an identity has nothing to exempt.
  (signals error (evaluate-plugin-compatibility
                  (manifest "engines" (manifest "dsh" "^9.0.0"))
                  :runtime-version "1.0.0")))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'plugin-compatibility-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness plugin compatibility Common Lisp port~%"
            passed)
    (unless passed
      (error "The plugin compatibility test suite failed."))
    passed))
