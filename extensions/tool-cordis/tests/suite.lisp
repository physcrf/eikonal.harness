;;;; suite.lisp --- the inspection query and its page

(in-package #:eikonal.harness.extensions.tool-cordis/tests)

(def-suite tool-cordis-suite :description "The tool-cordis inspection query.")

(in-suite tool-cordis-suite)

(defun refused-p (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (error () (setf caught t)))
    caught))

(test a-query-defaults-its-page
  (let ((query (parse-config-query '())))
    (is (null (getf query :entry)))
    (is (null (getf query :name)))
    (is (= 0 (getf query :offset)))
    (is (= 25 (getf query :limit))))
  ;; A stated page is kept.
  (let ((query (parse-config-query (list :offset 3 :limit 100))))
    (is (= 3 (getf query :offset)))
    (is (= 100 (getf query :limit)))))

(test a-query-refuses-malformed-fields
  (dolist (input '((:offset -1) (:offset 1.5) (:limit 0) (:limit 101)
                   (:entry "") (:entry 5) (:name "")))
    (is (refused-p (lambda () (parse-config-query input)))))
  ;; The limit message names the bound.
  (let ((message (handler-case (progn (parse-config-query (list :limit 101)) nil)
                   (error (condition) (princ-to-string condition)))))
    (is (search "from 1 to 100" message))))

(test an-entry-status-follows-the-original-order
  ;; A carrier is first, whatever else is true of it.
  (is (eq :tree (config-status t nil "uid" nil :native)))
  (is (eq :tree (config-status nil t "uid" nil :native)))
  ;; Then a missing or disabled fiber.
  (is (eq :inactive (config-status nil nil nil nil :native)))
  (is (eq :inactive (config-status nil nil "uid" t :native)))
  ;; Then Config presence and its kind.
  (is (eq :absent (config-status nil nil "uid" nil nil)))
  (is (eq :schema (config-status nil nil "uid" nil :native)))
  (is (eq :unsupported (config-status nil nil "uid" nil (list :foreign)))))

(test a-page-carries-its-total-and-next-offset
  (let ((listings (loop for index from 1 to 5
                        collect (list :id (format nil "e~a" index)
                                      :patch-id (format nil "e~a" index)
                                      :name "tool-bash" :status :schema))))
    ;; First page of two.
    (let ((page (page-config-listings listings (parse-config-query (list :limit 2)))))
      (is (= 2 (length (getf page :entries))))
      (is (= 5 (getf page :total)))
      (is (= 2 (getf page :next-offset))))
    ;; The last page has no next offset.
    (let ((page (page-config-listings listings (parse-config-query (list :offset 4 :limit 2)))))
      (is (= 1 (length (getf page :entries))))
      (is (null (getf page :next-offset))))
    ;; An exact name filter applies before paging.
    (let ((page (page-config-listings listings (parse-config-query (list :name "other")))))
      (is (null (getf page :entries)))
      (is (zerop (getf page :total))))
    ;; An offset past the end is an empty page, not an error.
    (let ((page (page-config-listings listings (parse-config-query (list :offset 9)))))
      (is (null (getf page :entries)))
      (is (null (getf page :next-offset))))))

(test an-unknown-entry-is-named
  (is (equal "unknown entry id \"nope\"" (unknown-entry-message "nope"))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'tool-cordis-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness tool-cordis inspection Common Lisp port~%"
            passed)
    (unless passed
      (error "The tool-cordis inspection test suite failed."))
    passed))
