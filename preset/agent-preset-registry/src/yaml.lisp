;;;; yaml.lisp --- entry-list YAML for a preset document
;;;;
;;;; Port of the `dump(plugins, { schema: entryListSchema, noRefs: true,
;;;; lineWidth: -1 })' call in packages/preset/agent-preset-registry/src/index.ts.
;;;;
;;;; The document a reader sees is the Loader's own dialect, so a `!!js' condition
;;;; reads as declared rather than as an expression object.  This port has no
;;;; general YAML writer, so the serializer here covers exactly what a preset
;;;; composition is: a sequence of plugin rows, each an ordered map of scalars
;;;; and nested configs, with group rows holding a nested sequence.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The dialect is stated, not inherited from js-yaml
;;;;     js-yaml emits a plain `!!js' tag whose body is the expression SOURCE.
;;;;     Here an expression is `(:EXPR FORM)' and only the form survives, so the
;;;;     tag carries `(FORMAT NIL "~s" FORM)'.  The tag and the shape are the
;;;;     same; the body is a printed form rather than the original source text.
;;;;   Scalars are quoted conservatively
;;;;     js-yaml quotes only what needs it.  This writer quotes every string that
;;;;     is empty, reserved, number-like, or carries anything outside the safe
;;;;     set, so a round trip through the Loader's parser cannot change a value.
;;;;     A plain string here is therefore always a safe token.
;;;;   No anchors, aliases, or wrapping
;;;;     `noRefs' and `lineWidth: -1' are the semantics this writer states
;;;;     directly: values are emitted where they occur and never folded.

(in-package #:eikonal.harness.preset.agent-preset-registry)

(alexandria:define-constant +yaml-reserved-scalars+ '("true" "false" "null" "yes" "no" "on" "off" "~")
  :test #'equalp
  :documentation "Words a YAML parser may read as a non-string scalar, so they are always quoted.")

(alexandria:define-constant +yaml-safe-characters+ "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_./@-+"
  :test #'equalp
  :documentation "Characters that may appear unquoted in a plain scalar.")

(defun %yaml-plain-p (string)
  "Whether STRING may be emitted without quotes.

A plain scalar here starts with a letter or underscore (never a digit, so it
cannot read as a number), holds only safe characters, and is not a reserved word."
  (and (plusp (length string))
       (not (member string +yaml-reserved-scalars+ :test #'string-equal))
       (let ((first (char string 0)))
         (or (alpha-char-p first) (char= first #\_)))
       (every (lambda (character)
                (find character +yaml-safe-characters+ :test #'char=))
              string)))

(defun %yaml-string (string)
  "STRING as a YAML scalar: plain when safe, otherwise double-quoted and escaped."
  (if (%yaml-plain-p string)
      string
      (with-output-to-string (out)
        (write-char #\" out)
        (loop for character across string
              do (case character
                   (#\" (write-string "\\\"" out))
                   (#\\ (write-string "\\\\" out))
                   (#\Newline (write-string "\\n" out))
                   (t (write-char character out))))
        (write-char #\" out))))

(defun %yaml-scalar (value)
  "VALUE as one inline YAML scalar."
  (cond
    ((eq value t) "true")
    ((null value) "null")
    ((stringp value) (%yaml-string value))
    ((numberp value) (princ-to-string value))
    ((cordis-loader:expr-p value)
     (format nil "!!js ~s" (cordis-loader:expr-form value)))
    (t (error "entry-list YAML cannot render ~s as a scalar" value))))

(defun %yaml-inline-collection-p (value)
  "Whether VALUE is an empty collection the writer states inline."
  (or (eq value +empty-object+)
      (and (vectorp value) (not (stringp value)) (zerop (length value)))))

(defun %yaml-inline-collection (value)
  (if (eq value +empty-object+) "{}" "[]"))

(defun %yaml-key (key)
  "KEY as a YAML map key."
  (cond
    ((stringp key) (%yaml-string key))
    ((symbolp key) (string-downcase (symbol-name key)))
    (t (error "entry-list YAML cannot render ~s as a key" key))))

(defun %yaml-value-lines (value indent)
  "VALUE's block lines at INDENT, or NIL when VALUE is an inline scalar."
  (cond
    ((%yaml-inline-collection-p value) nil)
    ((and (vectorp value) (not (stringp value)))
     (%yaml-sequence-lines value indent))
    ((and (consp value) (not (cordis-loader:expr-p value)))
     (%yaml-mapping-lines value indent))
    (t nil)))

(defun %yaml-mapping-lines (object indent)
  "OBJECT's entries as mapping lines at INDENT."
  (let ((pad (make-string indent :initial-element #\Space))
        (lines '()))
    (loop for (key value) on object by #'cddr
          do (let ((prefix (format nil "~a~a:" pad (%yaml-key key))))
               (if (%yaml-inline-collection-p value)
                   (push (format nil "~a ~a" prefix (%yaml-inline-collection value)) lines)
                   (let ((nested (%yaml-value-lines value (+ indent 2))))
                     (if nested
                         (progn (push prefix lines)
                                (dolist (line nested) (push line lines)))
                         (push (format nil "~a ~a" prefix (%yaml-scalar value)) lines))))))
    (nreverse lines)))

(defun %yaml-sequence-lines (rows indent)
  "ROWS as sequence lines at INDENT."
  (let ((pad (make-string indent :initial-element #\Space))
        (lines '()))
    (loop for row across rows
          do (cond
               ((%yaml-inline-collection-p row)
                (push (format nil "~a- ~a" pad (%yaml-inline-collection row)) lines))
               ((%entry-row-p row)
                (let ((keys '())
                      (first-p t))
                  (loop for (key value) on row by #'cddr
                        do (let ((prefix (if first-p
                                             (format nil "~a- ~a:" pad (%yaml-key key))
                                             (format nil "~a  ~a:" pad (%yaml-key key)))))
                             (setf first-p nil)
                             (if (%yaml-inline-collection-p value)
                                 (push (format nil "~a ~a" prefix
                                               (%yaml-inline-collection value))
                                       keys)
                                 (let ((nested (%yaml-value-lines value (+ indent 4))))
                                   (if nested
                                       (progn (push prefix keys)
                                              (dolist (line nested) (push line keys)))
                                       (push (format nil "~a ~a" prefix (%yaml-scalar value))
                                             keys))))))
                  (dolist (line (nreverse keys)) (push line lines))))
               (t (push (format nil "~a- ~a" pad (%yaml-scalar row)) lines))))
    (nreverse lines)))

(defun entry-list-yaml (rows)
  "ROWS — a parsed Cordis entry list — as the entry-list YAML dialect.

Answers a string, one line per row entry, with a trailing newline.  Rows are
emitted in the order they were written and values stay where they occur: no
anchors, aliases, or folded lines are produced."
  (unless (and (vectorp rows) (not (stringp rows)))
    (error "entry-list YAML requires a list of plugin rows"))
  (format nil "~{~a~%~}" (%yaml-sequence-lines rows 0)))
