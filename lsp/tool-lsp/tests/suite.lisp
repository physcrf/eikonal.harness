;;;; suite.lisp --- arguments, locations, hover, and URIs

(in-package #:eikonal.harness.lsp.tool-lsp/tests)

(def-suite tool-lsp-suite :description "The LSP tool's arguments and rendering.")

(in-suite tool-lsp-suite)

(defun args (&rest overrides)
  (append overrides (list "operation" "hover" "file_path" "/w/a.ts"
                          "line" 3 "character" 5)))

(defun location (uri line character)
  (list :uri uri
        :range (list :start (list :line line :character character)
                     :end (list :line line :character (1+ character)))))

;;; ---------------------------------------------------------------------------
;;; Arguments
;;;

(test arguments-convert-one-based-coordinates-to-zero-based
  (let ((parsed (parse-lsp-args (args))))
    (is (equal "hover" (getf parsed :operation)))
    (is (equal "/w/a.ts" (getf parsed :file-path)))
    (is (= 2 (getf (getf parsed :position) :line)))
    (is (= 4 (getf (getf parsed :position) :character))))
  ;; Zero and negative coordinates are refused, as is an unknown operation and a blank path.
  (is (search "line must be a positive integer" (refusal-of (lambda () (parse-lsp-args (args "line" 0))))))
  (is (search "character must be a positive integer"
              (refusal-of (lambda () (parse-lsp-args (args "character" -1))))))
  (is (search "operation must be one of goToDefinition, findReferences, goToImplementation, hover"
              (refusal-of (lambda () (parse-lsp-args (args "operation" "rename"))))))
  (is (search "file_path must be a non-empty string"
              (refusal-of (lambda () (parse-lsp-args (args "file_path" "  ")))))))

;;; ---------------------------------------------------------------------------
;;; Bounding
;;;

(test a-result-inside-the-budget-is-untouched
  (is (equal "short" (bound-result "short" 100 "locations"))))

(test the-truncation-notice-is-counted-inside-the-budget
  ;; A budget wide enough for text plus the notice keeps both.
  (let ((bounded (bound-result (make-string 90 :initial-element #\a) 60 "locations")))
    (is (<= (length bounded) 60))
    (is (search "… locations truncated (limit 60 characters)." bounded)))
  ;; A budget too small for the notice keeps a prefix of the notice itself.
  (let ((bounded (bound-result (make-string 50 :initial-element #\a) 10 "hover")))
    (is (<= (length bounded) 10))))

;;; ---------------------------------------------------------------------------
;;; Locations
;;;

(test no-locations-says-so
  (is (equal "No results." (format-locations '() "file:///w/" 10 1000))))

(test locations-are-grouped-by-file-in-first-seen-order
  (let ((text (format-locations (list (location "file:///w/a.ts" 0 0)
                                      (location "file:///w/b.ts" 1 2)
                                      (location "file:///w/a.ts" 2 4))
                                "file:///w/" 10 1000)))
    ;; a.ts's two entries come first (the file was seen first), then b.ts.
    (is (equal (format nil "a.ts:1:1~%a.ts:3:5~%b.ts:2:3") text))))

(test a-count-cap-omits-the-tail-and-says-how-many
  (let* ((locations (loop for index from 0 below 5
                          collect (location "file:///w/a.ts" index 0)))
         (text (format-locations locations "file:///w/" 2 1000)))
    (is (= 2 (length (remove-if-not (lambda (line) (search "a.ts:" line))
                                     (uiop:split-string text :separator '(#\Newline))))))
    (is (search "… 3 more locations omitted (limit 2)." text)))
  ;; The singular form.
  (is (search "… 1 more location omitted (limit 1)."
              (format-locations (list (location "file:///w/a.ts" 0 0)
                                      (location "file:///w/a.ts" 1 0))
                                "file:///w/" 1 1000))))

;;; ---------------------------------------------------------------------------
;;; Hover and URIs
;;;

(test hover-renders-or-reports-nothing
  (is (equal "the answer" (format-hover (list :contents "the answer") 100)))
  (is (equal "No hover information." (format-hover nil 100))))

(test a-file-uri-becomes-a-workspace-relative-path
  (is (equal "a.ts" (render-uri "file:///w/a.ts" "file:///w/")))
  (is (equal "." (render-uri "file:///w/" "file:///w/")))
  ;; Outside the workspace the absolute path is shown.
  (is (equal "/etc/x" (render-uri "file:///etc/x" "file:///w/")))
  ;; A sibling directory that shares the prefix is outside.
  (is (equal "/w2/a" (render-uri "file:///w2/a" "file:///w/")))
  ;; A non-file URI stays verbatim.
  (is (equal "https://x/y" (render-uri "https://x/y" "file:///w/")))
  (is (equal "file:not-a-url" (render-uri "file:not-a-url" "file:///w/"))))

(eikonal.harness.util.test-support:define-test-runner run-tests tool-lsp-suite "Harness LSP tool Common Lisp port")
