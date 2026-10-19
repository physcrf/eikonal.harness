;;;; directory.lisp --- the child's starting directory

(in-package #:eikonal.harness.subagent.subagent/tests)

(in-suite subagent-suite)

(test an-absolute-request-is-used-as-given
  (is (equal "/opt/checkout"
             (resolve-subagent-directory "/opt/checkout" "/work"))))

(test a-relative-request-resolves-against-the-parent
  ;; A resolved path keeps POSIX spelling; a trailing slash is not added.
  (is (equal "/work/src"
             (resolve-subagent-directory "src" "/work/")))
  ;; A missing request addresses the parent itself.
  (is (equal "/work/"
             (resolve-subagent-directory nil "/work/")))
  (is (equal "/work/"
             (resolve-subagent-directory "." "/work/")))
  ;; Parent traversal is resolved by the merge, not left in the answer.
  (is (equal "/work"
             (resolve-subagent-directory ".." "/work/src/")))
  (is (equal "/work/other"
             (resolve-subagent-directory "../other" "/work/src/"))))

(test a-child-directory-resolves-a-request-against-the-parent
  ;; A stated absolute request stands; a relative one resolves against the parent.
  (is (equal "/opt/x" (resolve-subagent-directory "/opt/x" "/work")))
  (is (equal "/work/sub" (resolve-subagent-directory "sub" "/work"))))
