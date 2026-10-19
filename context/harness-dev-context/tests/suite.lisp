;;;; suite.lisp --- the harness development context

(in-package #:eikonal.harness.context.harness-dev-context/tests)

(def-suite dev-context-suite :description "The harness development context.")

(in-suite dev-context-suite)

(defun system-message (&optional (text "prompt"))
  (list :type :system-message
        :data (list :message
                    (list :content (vector (list "type" "text" "text" text))))))

(defun paragraph (descriptor value)
  (format nil "~a~s~a" (getf descriptor :prefix) value (getf descriptor :suffix)))

(test the-section-texts-carry-the-guidance
  (is (search "path- and URL-free" "path- and URL-free")) ; documentation sanity
  (is (search +harness-source-guidance+ +harness-source-prompt+))
  (is (search +web-surface-guidance+ +web-surface-prompt+))
  (is (equal "harness:source" +harness-source+))
  (is (equal "app:web-surface" +web-surface+)))

(test a-single-line-paragraph-is-extracted
  (let ((prompt (concatenate 'string
                             "before text "
                             (paragraph +legacy-source+ "/checkout")
                             " after text")))
    (is (equal (paragraph +legacy-source+ "/checkout")
               (legacy-paragraph prompt +legacy-source+))))
  ;; A multi-line paragraph is not admitted.
  (let ((prompt (format nil "~a~%continued~a"
                        (getf +legacy-source+ :prefix)
                        (getf +legacy-source+ :suffix))))
    (is (null (legacy-paragraph prompt +legacy-source+))))
  ;; A missing prefix or suffix answers NIL.
  (is (null (legacy-paragraph "unrelated" +legacy-source+)))
  (is (null (legacy-paragraph (getf +legacy-source+ :prefix) +legacy-source+))))

(test a-logged-prompt-folds-its-paragraphs
  (let* ((source (paragraph +legacy-source+ "/checkout"))
         (web (paragraph +legacy-web-surface+ "http://gui"))
         (folded (fold-legacy-prompt +admitted-nothing+
                                     (system-message (concatenate 'string source " " web)))))
    (is (equal source (admitted-value folded :source)))
    (is (equal web (admitted-value folded :web)))))

(test other-events-and-versions-keep-the-state
  (let ((state (list :source "s" :web "w")))
    ;; A non-system event.
    (is (eq state (fold-legacy-prompt state (list :type :user-message))))
    ;; An emptied version keeps the previous state.
    (is (eq state (fold-legacy-prompt state (system-message ""))))
    ;; A message with two blocks is not a prompt version.
    (let ((two (list :type :system-message
                     :data (list :message
                                 (list :content (vector (list "type" "text" "text" "a")
                                                        (list "type" "text" "text" "b")))))))
      (is (eq state (fold-legacy-prompt state two))))
    ;; A prompt with no admitted paragraphs folds to an empty state.
    (let ((empty (fold-legacy-prompt state (system-message "unrelated prompt"))))
      (is (null (admitted-value empty :source)))
      (is (null (admitted-value empty :web))))))

(test an-unchanged-fold-answers-the-same-state
  (let* ((source (paragraph +legacy-source+ "/checkout"))
         (state (fold-legacy-prompt +admitted-nothing+ (system-message source))))
    (is (eq state (fold-legacy-prompt state (system-message source))))))

(test the-frozen-paragraphs-state-their-fixed-text
  (is (search "implementation checkout is at" (getf +legacy-source+ :prefix)))
  (is (search "never infer the working directory from this path"
              (getf +legacy-source+ :suffix)))
  (is (search "Web GUI at" (getf +legacy-web-surface+ :prefix))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'dev-context-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness dev-context Common Lisp port~%"
            passed)
    (unless passed
      (error "The harness dev-context test suite failed."))
    passed))
