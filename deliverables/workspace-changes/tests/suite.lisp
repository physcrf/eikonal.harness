;;;; suite.lisp --- the numstat parser and path helpers

(in-package #:eikonal.harness.deliverables.workspace-changes/tests)

(def-suite workspace-changes-suite :description "The workspace-changes numstat parser.")

(in-suite workspace-changes-suite)

(defun nul (&rest records)
  "RECORDS each terminated by NUL, as git writes them."
  (with-output-to-string (out)
    (dolist (record records)
      (write-string record out)
      (write-char #\Null out))))

(test a-plain-record-carries-its-counts
  (let ((entries (parse-numstat (nul (format nil "3~c5~csrc/a.lisp" #\Tab #\Tab)))))
    (is (= 1 (length entries)))
    (is (equal "src/a.lisp" (numstat-entry-path (first entries))))
    (is (= 3 (numstat-entry-added (first entries))))
    (is (= 5 (numstat-entry-deleted (first entries))))
    (is (not (numstat-entry-binary-p (first entries))))
    (is (null (numstat-entry-old-path (first entries))))))

(test a-rename-record-carries-the-old-path
  (let ((entries (parse-numstat (nul (format nil "1~c2~c" #\Tab #\Tab)
                                        "src/old.lisp"
                                        "src/new.lisp"))))
    (is (= 1 (length entries)))
    (is (equal "src/new.lisp" (numstat-entry-path (first entries))))
    (is (equal "src/old.lisp" (numstat-entry-old-path (first entries))))
    (is (= 1 (numstat-entry-added (first entries))))
    (is (= 2 (numstat-entry-deleted (first entries))))))

(test a-binary-record-counts-zero
  (let ((entries (parse-numstat (nul (format nil "-~c-~cimg/logo.png" #\Tab #\Tab)))))
    (is (numstat-entry-binary-p (first entries)))
    (is (= 0 (numstat-entry-added (first entries))))
    (is (= 0 (numstat-entry-deleted (first entries))))
    ;; Totals ignore binary files rather than guessing.
    (is (equal '(:added 0 :deleted 0) (numstat-totals entries)))))

(test a-file-name-may-contain-its-own-tabs
  ;; Only the first two tabs separate fields.
  (let* ((record (format nil "1~c0~csrc/a~cb.lisp" #\Tab #\Tab #\Tab))
         (entries (parse-numstat (nul record))))
    (is (equal (format nil "src/a~cb.lisp" #\Tab) (numstat-entry-path (first entries))))))

(test a-truncated-or-malformed-output-is-refused
  (flet ((refused-p (output)
           (let ((caught nil))
             (handler-case (parse-numstat output)
               (error () (setf caught t)))
             caught)))
    ;; No terminator: the output was truncated.
    (is (refused-p (format nil "1~c0~ca.lisp" #\Tab #\Tab)))
    ;; A record without its second tab.
    (is (refused-p (nul "1")))
    ;; A rename record whose old and new paths are missing.
    (is (refused-p (nul (format nil "1~c2~c" #\Tab #\Tab))))))

(test the-path-helpers-are-segment-aware
  (is (equal "a/b" (to-posix-path "a\\b" #\\)))
  (is (equal "a/b" (to-posix-path "a/b")))
  ;; Containment needs a whole segment.
  (is (path-inside-p "/work/project" "/work/project"))
  (is (path-inside-p "/work/project" "/work/project/a.lisp"))
  (is (not (path-inside-p "/work/project" "/work/project-2/a.lisp")))
  (is (not (path-inside-p "/work/project" "/work/proj")))
  ;; A trailing separator on either side does not change the answer.
  (is (path-inside-p "/work/project/" "/work/project/a.lisp")))

(eikonal.harness.util.test-support:define-test-runner run-tests workspace-changes-suite "Harness workspace changes Common Lisp port")
