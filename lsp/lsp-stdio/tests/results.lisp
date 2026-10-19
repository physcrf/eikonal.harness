;;;; results.lisp --- navigation and hover results

(in-package #:eikonal.harness.lsp.lsp-stdio/tests)

(in-suite lsp-stdio-suite)

(defun range (start-line start-char end-line end-char)
  (list "start" (list "line" start-line "character" start-char)
        "end" (list "line" end-line "character" end-char)))

(defun malformed-p (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (lsp-malformed-response (condition) (setf caught (lsp-malformed-response-message condition))))
    caught))

;;; ---------------------------------------------------------------------------
;;; Navigation
;;;

(test a-location-maps-directly
  (let* ((payload (list "uri" "file:///a.lisp" "range" (range 1 0 1 4)))
         (locations (normalize-locations payload)))
    (is (= 1 (length locations)))
    (is (equal "file:///a.lisp" (getf (first locations) :uri)))
    (is (= 1 (getf (getf (getf (first locations) :range) :start) :line)))
    (is (= 4 (getf (getf (getf (first locations) :range) :end) :character)))))

(test a-location-link-maps-its-target
  (let* ((payload (list "targetUri" "file:///b.lisp"
                        "targetSelectionRange" (range 2 1 2 9)
                        "targetRange" (range 0 0 5 0)))
         (locations (normalize-locations payload)))
    (is (equal "file:///b.lisp" (getf (first locations) :uri)))
    (is (= 9 (getf (getf (getf (first locations) :range) :end) :character)))))

(test an-array-of-locations-keeps-its-order
  (let* ((payload (vector (list "uri" "file:///a" "range" (range 0 0 0 1))
                          (list "uri" "file:///b" "range" (range 0 0 0 2))))
         (locations (normalize-locations payload)))
    (is (equal '("file:///a" "file:///b") (mapcar (lambda (location) (getf location :uri))
                                                  locations)))))

(test a-null-navigation-is-no-locations
  (is (null (normalize-locations nil)))
  (is (null (normalize-locations (vector)))))

(test a-malformed-navigation-is-refused
  ;; A missing payload, a non-object entry, an object that is neither shape, and a bad range.
  (is (malformed-p (lambda () (normalize-locations :undefined))))
  (is (malformed-p (lambda () (normalize-locations (vector 42)))))
  (is (malformed-p (lambda () (normalize-locations (list "uri" "file:///a")))))
  (is (malformed-p (lambda () (normalize-locations (list "uri" "file:///a"
                                                        "range" (list "start" (list "line" -1
                                                                                    "character" 0)))))))
  ;; A fractional coordinate is not a position.
  (is (malformed-p (lambda () (normalize-locations
                               (list "uri" "file:///a" "range" (range 0 0.5 0 1)))))))

;;; ---------------------------------------------------------------------------
;;; Hover
;;;

(test a-string-hover-is-verbatim
  (is (equal "the answer" (getf (normalize-hover (list "contents" "the answer")) :contents))))

(test markup-content-uses-its-value
  (is (equal "**bold**" (getf (normalize-hover (list "contents" (list "kind" "markdown"
                                                                    "value" "**bold**")))
                               :contents))))

(test a-language-tagged-string-becomes-a-fenced-block
  (is (equal (format nil "```lisp~%(defun f ())~%```")
             (getf (normalize-hover (list "contents" (list "language" "lisp"
                                                           "value" "(defun f ())")))
                   :contents))))

(test an-array-of-contents-joins-with-a-blank-line
  (let ((hover (normalize-hover (list "contents" (vector "first"
                                                         (list "language" "lisp" "value" "x"))))))
    (is (equal (format nil "first~%~%```lisp~%x~%```") (getf hover :contents)))))

(test a-hover-range-is-normalized-and-an-empty-hover-is-none
  ;; The range comes back in the seam's shape.
  (let ((hover (normalize-hover (list "contents" "x" "range" (range 3 2 3 5)))))
    (is (= 2 (getf (getf (getf hover :range) :start) :character))))
  ;; Empty contents answer no hover at all.
  (is (null (normalize-hover (list "contents" ""))))
  (is (null (normalize-hover nil))))

(test a-malformed-hover-is-refused
  (is (malformed-p (lambda () (normalize-hover :undefined))))
  (is (malformed-p (lambda () (normalize-hover "just a string"))))
  (is (malformed-p (lambda () (normalize-hover (list "contents" nil)))))
  (is (malformed-p (lambda () (normalize-hover (list "contents" (list "kind" "html" "value" "x"))))))
  (is (malformed-p (lambda () (normalize-hover (list "contents" "x" "range" (list "start" (list "line" 0))))))))
