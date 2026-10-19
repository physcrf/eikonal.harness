;;;; env.lisp --- parsing a `.env` file and layering two of them

(in-package #:eikonal.harness.boot.app-boot/tests)

(in-suite app-boot-suite)

;;; ---------------------------------------------------------------------------
;;; Parsing one file
;;; ---------------------------------------------------------------------------

(test a-plain-assignment-is-one-pair
  (is (equal '(("A" . "1")) (parse-env "A=1")))
  (is (equal '(("A" . "1") ("B" . "2")) (parse-env (lines "A=1" "B=2"))))
  ;; a name with no value keeps an empty one
  (is (equal '(("A" . "")) (parse-env "A="))))

(test comments-blank-lines-and-lines-without-an-assignment-are-skipped
  (is (equal '(("A" . "1")) (parse-env (lines "# a comment" "" "A=1" "   "))))
  (is (equal '(("B" . "1")) (parse-env (lines "A" "B=1"))))
  ;; a `#` after a value starts a comment rather than being part of it
  (is (equal '(("A" . "1")) (parse-env (lines "A=1 # trailing"))))
  (is (equal '(("A" . "1")) (parse-env (lines "A=1#c")))))

(test the-export-keyword-must-be-followed-by-a-space
  (is (equal '(("A" . "1")) (parse-env (lines "export A=1"))))
  ;; a tab is not the separator the keyword is recognized by
  (is (equal (list (cons (format nil "export~cA" #\Tab) "1"))
             (parse-env (lines (format nil "export~cA=1" #\Tab)))))
  ;; trimming the key leaves no space for the test to find
  (is (equal '(("export" . "1")) (parse-env (lines "export =1")))))

(test a-quoted-value-keeps-what-the-quotes-cover
  (is (equal '(("A" . "x y")) (parse-env (lines "A=\"x y\""))))
  (is (equal '(("A" . "  x  ")) (parse-env (lines "A='  x  '"))))
  ;; only `\n` is unescaped, and only inside double quotes
  (is (equal (list (cons "A" (format nil "x~%y")))
             (parse-env (lines "A=\"x\\ny\""))))
  (is (equal '(("A" . "x\\ny")) (parse-env (lines "A='x\\ny'"))))
  ;; the rest of the line after the closing quote is ignored
  (is (equal '(("A" . "x")) (parse-env (lines "A=\"x\" trailing")))))

(test an-unterminated-quote-falls-back-to-the-rest-of-the-line
  ;; the quote is kept, and the scan stops at the line's end rather than at the
  ;; text's, so the next line is still read
  (is (equal '(("A" . "\"x") ("B" . "1")) (parse-env (lines "A=\"x" "B=1")))))

(test a-name-that-appears-twice-keeps-its-position-and-its-last-value
  (is (equal '(("A" . "2") ("B" . "1")) (parse-env (lines "A=1" "B=1" "A=2")))))

(test carriage-returns-are-removed-rather-than-treated-as-line-breaks
  (is (equal '(("A" . "1") ("B" . "2"))
             (parse-env (format nil "A=1~c~%B=2~c~%" #\Return #\Return)))))

;;; ---------------------------------------------------------------------------
;;; What a discovered file may not set
;;; ---------------------------------------------------------------------------

(test bootstrap-only-names-are-the-inherited-environments-own
  (is (is-bootstrap-only "PATH"))
  ;; the test is case-insensitive, because a name is folded before it is compared
  (is (is-bootstrap-only "path"))
  (is (is-bootstrap-only "LD_PRELOAD"))
  (is (is-bootstrap-only "HTTP_PROXY"))
  (is (is-bootstrap-only "DSH_HOME"))
  (is (is-bootstrap-only "XDG_DATA_HOME"))
  (is (is-bootstrap-only "DYLD_INSERT_LIBRARIES"))
  (is (is-bootstrap-only "BASH_FUNC_foo%%"))
  (is (not (is-bootstrap-only "APP_BOOT_TEST_PLAIN")))
  ;; a prefix has to be a whole prefix, not merely a substring
  (is (not (is-bootstrap-only "MY_DSH_HOME"))))

;;; ---------------------------------------------------------------------------
;;; Applying one layer
;;; ---------------------------------------------------------------------------

(test load-env-applies-the-file-it-finds
  (let ((directory (scratch-directory "load-env"))
        (name (unique-name "APP_BOOT_TEST_ENV_")))
    (write-env-file directory (format nil "~a=loaded~%" name))
    (is (null (load-env "test" (namestring directory))))
    (is (equal "loaded" (uiop:getenv name)))))

(test load-env-leaves-the-environment-alone-when-the-file-is-absent
  (let ((directory (scratch-directory "load-env-absent")))
    (ensure-directories-exist directory)
    (is (null (load-env "test" (namestring directory))))))

;;; ---------------------------------------------------------------------------
;;; Layering two of them
;;; ---------------------------------------------------------------------------

(test a-project-layer-that-sets-a-bootstrap-name-is-refused
  (let* ((project (scratch-directory "project-bootstrap"))
         (home (scratch-directory "home-bootstrap")))
    (write-env-file project (lines "PATH=/not/this/one"))
    (with-dsh-home ((namestring home))
      (is (search "only the launching environment may set"
                  (handler-case (progn (load-layered-env "test" (namestring project))
                                       "")
                    (error (condition) (princ-to-string condition))))))))

(test the-home-layer-may-still-set-a-proxy
  ;; the invoking directory's file travels with a clone, so it keeps refusing them;
  ;; the home file is the user's own, and DSH_HOME is itself bootstrap-only, so no
  ;; `.env` can relocate this exemption
  (let* ((project (scratch-directory "project-proxy"))
         (home (scratch-directory "home-proxy")))
    (ensure-directories-exist project)
    (write-env-file home (lines "HTTP_PROXY=http://proxy.test:1"))
    (with-dsh-home ((namestring home))
      (let* ((snapshot (load-layered-env "test" (namestring project)))
             (entry (eikonal.harness.util.launch-environment:launch-environment-get
                     snapshot "HTTP_PROXY")))
        ;; the value is the home file's, unless the process already carried one
        (is (member (eikonal.harness.util.launch-environment:launch-environment-entry-source entry)
                    '(:user-env :process)))))))

(test the-snapshot-records-which-layer-supplied-each-value
  (let* ((project (scratch-directory "project-layers"))
         (home (scratch-directory "home-layers"))
         (name (unique-name "APP_BOOT_TEST_LAYER_")))
    (write-env-file project (format nil "~a=from-project~%" name))
    (ensure-directories-exist home)
    (with-dsh-home ((namestring home))
      (let ((snapshot (load-layered-env "test" (namestring project))))
        (let ((entry (eikonal.harness.util.launch-environment:launch-environment-get snapshot name)))
          (is (equal "from-project"
                     (eikonal.harness.util.launch-environment:launch-environment-entry-value entry)))
          (is (eq :project-env
                  (eikonal.harness.util.launch-environment:launch-environment-entry-source entry))))
        ;; the inherited environment is a layer of the snapshot in its own right
        (let ((path (eikonal.harness.util.launch-environment:launch-environment-get snapshot "PATH")))
          (is (eq :process
                  (eikonal.harness.util.launch-environment:launch-environment-entry-source path))))))))

(test the-home-layer-is-not-read-when-it-is-the-invoking-directory
  ;; the two layers would be the same file, so it is read once
  (let ((home (scratch-directory "home-is-cwd"))
        (name (unique-name "APP_BOOT_TEST_SAME_")))
    (write-env-file home (format nil "~a=once~%" name))
    (with-dsh-home ((namestring home))
      (let* ((snapshot (load-layered-env "test" (namestring home)))
             (entry (eikonal.harness.util.launch-environment:launch-environment-get snapshot name)))
        (is (eq :project-env
                (eikonal.harness.util.launch-environment:launch-environment-entry-source entry)))))))
