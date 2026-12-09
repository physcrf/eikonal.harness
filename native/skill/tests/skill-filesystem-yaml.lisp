;;;; yaml.lisp --- the frontmatter reader, tested directly
;;;;
;;;; Differences from the original:
;;;;
;;;;   The original has no frontmatter unit suite
;;;;     Its frontmatter cases run through the provider, because its `yaml' parse
;;;;     is a library call.  This port's reader is its own artifact, so the subset
;;;;     it promises — scalar resolution, quoting, block scalars, nesting, flow
;;;;     collections, and the refusals — is pinned here as well as through the
;;;;     provider, which keeps a reader regression from surfacing only as a
;;;;     cryptic catalog difference.

(in-package #:eikonal.harness.native.skill-filesystem/tests)

(in-suite skill-filesystem-suite)

;;; ---------------------------------------------------------------------------
;;; Reading a parsed mapping
;;; ---------------------------------------------------------------------------

(defun field (object key)
  "KEY's value in the string-keyed plist OBJECT."
  (loop for (name value) on object by #'cddr
        when (equal name key) return value))

(defun has-field-p (object key)
  "Whether the string-keyed plist OBJECT states KEY."
  (loop for (name) on object by #'cddr
        thereis (equal name key)))

;;; ---------------------------------------------------------------------------
;;; Scalars
;;; ---------------------------------------------------------------------------

(test plain-scalars-resolve-as-the-core-schema-resolves-them
  (multiple-value-bind (document mapping-p)
      (yaml-parse (format nil "integer: 1~%zero: 0~%yes: true~%no: false~%
~%null: null~%tilde: ~c~%word: yes~%decimal: 1.5~%" #\~))
    (is (eq t mapping-p))
    (is (eql 1 (field document "integer")))
    (is (eql 0 (field document "zero")))
    (is (eq t (field document "yes")))
    (is (null (field document "no")))
    (is (eq 'null (field document "null")))
    (is (eq 'null (field document "tilde")))
    ;; `yes' is a string in the 1.2 core schema, which is what the invocation
    ;; grammar's own string branch then reads.
    (is (string= "yes" (field document "word")))
    ;; Floats stay strings: no frontmatter field this provider reads is one.
    (is (string= "1.5" (field document "decimal")))))

(test quoted-scalars-are-read-literally
  (multiple-value-bind (document mapping-p)
      (yaml-parse (format nil "double: \"true\"~%single: 'it''s'~%escaped: \"a\\\"b\"~%"))
    (is (eq t mapping-p))
    (is (string= "true" (field document "double")))
    (is (string= "it's" (field document "single")))
    (is (string= "a\"b" (field document "escaped")))))

(test an-inline-comment-does-not-reach-a-plain-scalar
  (let ((document (yaml-parse (format nil "a: value # trailing~%b: a#b~%"))))
    (is (string= "value" (field document "a")))
    (is (string= "a#b" (field document "b")))))

;;; ---------------------------------------------------------------------------
;;; Block scalars
;;; ---------------------------------------------------------------------------

(test block-scalars-honor-their-chomping-indicator
  (let ((document (yaml-parse
                   (format nil "clip: |~%  one~%  two~%strip: |-~%  one~%keep: |+~%  one~%"))))
    (is (string= (format nil "one~%two~%") (field document "clip")))
    (is (string= "one" (field document "strip")))
    ;; `|+' keeps the block's trailing newlines, which is one beyond the content.
    (is (string= (format nil "one~%~%") (field document "keep")))))

(test a-folded-block-scalar-folds-single-newlines
  (let ((document (yaml-parse (format nil "folded: >~%  one~%  two~%~%  three~%"))))
    (is (string= (format nil "one two~%three~%") (field document "folded")))))

;;; ---------------------------------------------------------------------------
;;; Structure
;;; ---------------------------------------------------------------------------

(test nested-mappings-and-flow-collections-are-read
  (multiple-value-bind (document mapping-p)
      (yaml-parse (format nil "metadata:~%  owner: tests~%  count: 2~%empty: []~%list: [x, y]~%
~%map: {k: v}~%"))
    (is (eq t mapping-p))
    (let ((metadata (field document "metadata")))
      (is (string= "tests" (field metadata "owner")))
      (is (eql 2 (field metadata "count"))))
    (is (equalp #() (field document "empty")))
    (is (equalp #("x" "y") (field document "list")))
    (is (string= "v" (field (field document "map") "k")))))

(test an-unterminated-flow-collection-is-refused
  (signals frontmatter-error (yaml-parse (format nil "a: [unclosed~%")))
  (signals frontmatter-error (yaml-parse "[")))

(test a-duplicate-key-is-refused
  (signals frontmatter-error (yaml-parse (format nil "a: 1~%a: 2~%"))))

(test carriage-returns-are-stripped-from-every-line
  (multiple-value-bind (document mapping-p)
      (yaml-parse (format nil "description: CRLF skill~%metadata:~%  marker: \"----\"~%"))
    (is (eq t mapping-p))
    (is (string= "CRLF skill" (field document "description")))
    (is (string= "----" (field (field document "metadata") "marker")))))

;;; ---------------------------------------------------------------------------
;;; The frontmatter split
;;; ---------------------------------------------------------------------------

(test parse-frontmatter-splits-data-from-body
  (let ((parsed (parse-frontmatter (format nil "---~%name: demo~%description: Demo~%---~%~%Body.~%"))))
    (is (string= "demo" (field (getf parsed :data) "name")))
    (is (string= (format nil "~%Body.~%") (getf parsed :body))))
  ;; A document with no trailing newline after the delimiter still parses, and
  ;; its body is empty.
  (let ((parsed (parse-frontmatter (format nil "---~%name: demo~%description: Demo~%---"))))
    (is (string= "" (getf parsed :body))))
  ;; A body trailing CRLF is kept; the caller trims it.
  (let ((parsed (parse-frontmatter (format nil "---~%name: demo~%description: Demo~%---~%~%Body.~%"))))
    (is (string= "Body." (string-trim eikonal.harness.native.skill-filesystem::+yaml-whitespace+
                                    (getf parsed :body))))))

(test parse-frontmatter-refuses-what-is-not-one
  ;; No opening delimiter.
  (is (null (parse-frontmatter "No frontmatter.")))
  ;; An opening delimiter with no closing one.
  (is (null (parse-frontmatter (format nil "---~%name: open"))))
  ;; A document root that is not a mapping.
  (is (null (parse-frontmatter (format nil "---~%[]~%---~%~%bad~%"))))
  (is (null (parse-frontmatter (format nil "---~%just a scalar~%---~%~%bad~%")))))
