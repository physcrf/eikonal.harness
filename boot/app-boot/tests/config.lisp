;;;; config.lisp --- which configuration file a run boots

(in-package #:eikonal.harness.boot.app-boot/tests)

(in-suite app-boot-suite)

(test a-relative-path-resolves-against-the-working-directory
  (is (equal "/base/cordis.lisp" (resolve-config-path "cordis.lisp" "normal" "/base")))
  (is (equal "/base/sub/cordis.lisp"
             (resolve-config-path "sub/cordis.lisp" "normal" "/base"))))

(test an-absolute-path-ignores-the-working-directory
  (is (equal "/elsewhere/cordis.lisp"
             (resolve-config-path "/elsewhere/cordis.lisp" "normal" "/base"))))

(test only-the-replay-mode-swaps-the-basename
  (is (equal "/base/cordis.lisp" (resolve-config-path "cordis.lisp" "record" "/base")))
  (is (equal "/base/cordis.lisp" (resolve-config-path "cordis.lisp" nil "/base")))
  (is (equal "/base/cordis.snapshot.lisp"
             (resolve-config-path "cordis.lisp" "replay" "/base"))))

(test a-replay-run-keeps-a-name-that-carries-no-suffix
  ;; the rule is a suffix replacement rather than a fixed filename, so a name the
  ;; harness does not write a snapshot beside is left where it is
  (is (equal "/base/other.lisp" (resolve-config-path "other.lisp" "replay" "/base")))
  (is (equal "/base/my-cordis.snapshot.lisp"
             (resolve-config-path "my-cordis.lisp" "replay" "/base")))
  (is (equal "/base/cordis.snapshot.lisp"
             (resolve-config-path "/base/cordis.lisp" "replay" "/base"))))
