;;;; suite.lisp --- the patch syntax and the text applier

(in-package #:eikonal.harness.fs.fs-patch/tests)

(def-suite fs-patch-suite :description "The Codex-style patch library port.")

(in-suite fs-patch-suite)

(defun patch-lines (&rest lines)
  "LINES joined with newlines, the shape a patch body arrives in."
  (format nil "~{~a~^~%~}" lines))

(defun operation-named (operations name)
  "The first operation whose path is NAME."
  (find name operations :key #'patch-operation-path :test #'string=))

;;; ---------------------------------------------------------------------------
;;; Parsing
;;; ---------------------------------------------------------------------------

(test a-patch-parses-into-ordered-operations
  (let* ((text (patch-lines
                "*** Begin Patch"
                "*** Add File: a.txt"
                "+one"
                "+two"
                "*** Delete File: b.txt"
                "*** Update File: c.txt"
                "*** Move to: d.txt"
                "@@ anchor"
                " context"
                "-old"
                "+new"
                "*** End Patch"))
         (operations (parse-patch text))
         (add (operation-named operations "a.txt"))
         (delete (operation-named operations "b.txt"))
         (update (operation-named operations "c.txt"))
         (hunk (first (patch-operation-hunks update))))
    (is (equal '(:add :delete :update)
               (mapcar #'patch-operation-kind operations)))
    (is (string= (format nil "one~%two~%") (patch-operation-content add)))
    (is (equal 5 (patch-operation-line-number delete)))
    (is (string= "d.txt" (patch-operation-move-to update)))
    (is (equal 6 (patch-operation-line-number update)))
    (is (string= "anchor" (patch-hunk-context hunk)))
    (is (equal 8 (patch-hunk-line-number hunk)))
    ;; The `-old'/`+new' pair is one hunk: removed and added lines are separate.
    (is (equal '("context" "old") (patch-hunk-old-lines hunk)))
    (is (equal '("context" "new") (patch-hunk-new-lines hunk)))))

(test an-end-of-file-hunk-is-marked-and-closes-the-update
  (let* ((text (patch-lines
                "*** Begin Patch"
                "*** Update File: a.txt"
                "@@"
                "-old"
                "+new"
                "*** End of File"
                "*** End Patch"))
         (hunk (first (patch-operation-hunks
                       (first (parse-patch text))))))
    (is (patch-hunk-is-end-of-file-p hunk))))

(test parsing-errors-name-the-original-line
  (flet ((reason-of (text)
           (handler-case (progn (parse-patch text) nil)
             (patch-parse-error (condition)
               (is (typep condition 'patch-parse-error))
               (patch-parse-error-reason condition)))))
    (is (search "Expected '*** Begin Patch'"
                (reason-of (patch-lines "*** Add File: a" "*** End Patch"))))
    (is (search "Expected '*** End Patch'"
                (reason-of (patch-lines "*** Begin Patch" "*** Delete File: a"))))
    ;; An update needs at least one non-empty hunk.
    (is (search "requires at least one hunk"
                (reason-of (patch-lines "*** Begin Patch"
                                        "*** Update File: a.txt"
                                        "*** End Patch"))))
    (is (search "must contain context"
                (reason-of (patch-lines "*** Begin Patch"
                                        "*** Update File: a.txt"
                                        "@@"
                                        "*** End Patch"))))
    ;; A body line must carry a context, added, or removed marker.
    (is (search "Expected a context"
                (reason-of (patch-lines "*** Begin Patch"
                                        "*** Update File: a.txt"
                                        "@@"
                                        "bad line"
                                        "*** End Patch"))))
    ;; An environment header is refused rather than guessed at.
    (is (search "Environment ID"
                (reason-of (patch-lines "*** Begin Patch"
                                        "*** Environment ID: abc"
                                        "*** End Patch"))))
    ;; The final marker must be the last line.
    (is (search "Expected '*** End Patch'"
                (reason-of (patch-lines "*** Begin Patch"
                                        "*** End Patch"
                                        "trailing"))))))

(test a-heredoc-wrapper-is-stripped-and-offsets-survive
  (let* ((text (patch-lines
                "<<EOF"
                "*** Begin Patch"
                "*** Delete File: a.txt"
                "*** End Patch"
                "EOF"))
         (operation (first (parse-patch text))))
    (is (eq :delete (patch-operation-kind operation)))
    ;; The wrapper lines still count in the original input's numbering.
    (is (equal 3 (patch-operation-line-number operation))))

  ;; Leading blank lines shift the reported numbers without changing the parse.
  (let* ((text (patch-lines ""
                            ""
                            "*** Begin Patch"
                            "*** Delete File: a.txt"
                            "*** End Patch"))
         (operation (first (parse-patch text))))
    (is (equal 4 (patch-operation-line-number operation)))))

(test an-empty-body-is-an-empty-patch
  (is (null (parse-patch (patch-lines "*** Begin Patch" "*** End Patch")))))

;;; ---------------------------------------------------------------------------
;;; Applying
;;; ---------------------------------------------------------------------------

(defun hunk (&key context old new eof)
  (make-patch-hunk :line-number 1 :context context
                   :old-lines (or old '()) :new-lines (or new '())
                   :is-end-of-file eof))

(test a-hunk-replaces-the-lines-it-removes
  (let ((result (apply-hunks (format nil "a~%b~%c~%")
                             (list (hunk :old '("b") :new '("B"))))))
    (is (getf result :ok))
    (is (string= (format nil "a~%B~%c~%") (getf result :after)))))

(test a-context-anchor-positions-the-search
  (let ((result (apply-hunks
                 (format nil "x~%dup~%y~%dup~%")
                 (list (hunk :context "y" :old '("dup") :new '("DUP"))))))
    (is (string= (format nil "x~%dup~%y~%DUP~%") (getf result :after)))))

(test an-insertion-goes-to-the-end-of-the-text
  (let ((result (apply-hunks "a" (list (hunk :new '("tail"))))))
    (is (string= (format nil "a~%tail~%") (getf result :after)))))

(test matching-tolerates-trailing-whitespace
  (let ((result (apply-hunks (format nil "b   ~%")
                             (list (hunk :old '("b") :new '("B"))))))
    (is (string= (format nil "B~%") (getf result :after)))))

(test matching-folds-quoted-punctuation
  (let ((result (apply-hunks (format nil "x")
                             (list (hunk :old (list (format nil "x")) :new '("y"))))))
    (is (string= (format nil "y~%") (getf result :after))))
  ;; An em dash in the file matches a hyphen in the patch.
  (let ((result (apply-hunks (format nil "a ~c b~%" (code-char #x2014))
                             (list (hunk :old (list "a - b") :new '("c"))))))
    (is (string= (format nil "c~%") (getf result :after)))))

(test a-missing-pattern-fails-without-partial-text
  (let ((result (apply-hunks (format nil "a~%")
                             (list (hunk :old '("nope") :new '("x"))))))
    (is (not (getf result :ok)))
    (is (eq :old-lines (getf (getf result :failure) :stage)))
    (is (equal '("nope") (getf (getf result :failure) :pattern)))
    (is (null (getf result :after)))))

(test an-end-of-file-hunk-matches-only-the-tail
  (let ((result (apply-hunks (format nil "a~%b~%")
                             (list (hunk :old '("a") :new '("A") :eof t)))))
    (is (not (getf result :ok))))
  (let ((result (apply-hunks (format nil "a~%b~%")
                             (list (hunk :old '("b") :new '("B") :eof t)))))
    (is (string= (format nil "a~%B~%") (getf result :after)))))

(test a-successful-result-always-ends-in-a-newline
  (is (string= (format nil "a~%") (getf (apply-hunks "a" nil) :after)))
  (is (string= (format nil "a~%b~%")
               (getf (apply-hunks (format nil "a~%") (list (hunk :new '("b"))))
                     :after))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests fs-patch-suite "Harness patch library Common Lisp port")
