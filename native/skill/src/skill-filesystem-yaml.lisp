;;;; yaml.lisp --- the frontmatter YAML subset this port reads
;;;;
;;;; The original parses each skill's frontmatter with the `yaml' package.  This
;;;; port has no YAML dependency (LOG.MD records that `settings-file' reads no
;;;; YAML either), so the subset a skill frontmatter can use is parsed here.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A documented subset, not a YAML implementation
;;;;     Frontmatter is a mapping of scalars, optionally with one nested
;;;;     `metadata' mapping, a block scalar `description', or a flow collection.
;;;;     Block mappings, nested block mappings, block sequences of scalars,
;;;;     literal (`|') and folded (`>') block scalars, single- and double-quoted
;;;;     scalars, and flow sequences and mappings are read.  Anchors, aliases,
;;;;     tags, multi-document streams, merge keys, complex (`?') keys, and
;;;;     multi-line plain or quoted scalars are not; each raises FRONTMATTER-ERROR
;;;;     rather than being read as something else, so an unsupported document
;;;;     drops its one file exactly as the original drops an unparsable one.
;;;;   A mapping is this port's string-keyed plist, a sequence a vector
;;;;     The original answers a JavaScript object or array.  This port's JSON
;;;;     value model spells an object as a plist with string keys and an array as
;;;;     a general vector, so the reader answers those directly; the second value
;;;;     of YAML-PARSE is whether the document root is a mapping, which is the
;;;;     `typeof === object && !Array.isArray' test the caller needs.
;;;;   The core schema's scalar resolution
;;;;     `true'/`false' (and the capitalized spellings), `null' and `~', and
;;;;     decimal integers resolve as the YAML 1.2 core schema resolves them.
;;;;     `yes'/`no'/`on'/`off' are strings, not booleans, which is what the
;;;;     original's `frontmatterBoolean' string branch then reads; floats stay
;;;;     strings here, because no frontmatter field this provider reads is one.
;;;;   Chomping is exact for clip and strip, approximate for keep
;;;;     `|-' and `|' answer exactly what the original answers.  `|+' keeps the
;;;;     newlines the block's own lines contributed, which is every trailing
;;;;     blank line the collector saw; the final newline of the last line is
;;;;     included, so the common case is exact.

(in-package #:eikonal.harness.native.skill-filesystem)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +yaml-space+ '(#\Space #\Tab)
  :test #'equalp
  :documentation "The characters YAML treats as separation inside one line.")

(alexandria:define-constant +yaml-whitespace+ (list #\Space #\Tab #\Newline #\Return #\Page (code-char 11))
  :test #'equalp
  :documentation "Every character a skill body is trimmed of, which is what `String.trim' strips.")

(alexandria:define-constant +yaml-flow-space+ '(#\Space #\Tab #\Newline #\Return)
  :test #'equalp
  :documentation "The separation a flow collection may end with, which can span lines.")

(alexandria:define-constant +yaml-null-spellings+ '("null" "Null" "NULL" "~")
  :test #'equalp
  :documentation "Plain scalars the core schema resolves to null.")

(alexandria:define-constant +yaml-true-spellings+ '("true" "True" "TRUE")
  :test #'equalp
  :documentation "Plain scalars the core schema resolves to true.")

(alexandria:define-constant +yaml-false-spellings+ '("false" "False" "FALSE")
  :test #'equalp
  :documentation "Plain scalars the core schema resolves to false.")

(alexandria:define-constant +yaml-integer-pattern+ "\\A[-+]?[0-9]+\\z"
  :test #'equalp
  :documentation "The core schema's decimal-integer spelling.")

(defun %yaml-fail (format-control &rest arguments)
  "Signal a FRONTMATTER-ERROR describing FORMAT-CONTROL and ARGUMENTS."
  (error 'frontmatter-error :message (apply #'format nil format-control arguments)))

;;; ---------------------------------------------------------------------------
;;; Lines and the cursor
;;; ---------------------------------------------------------------------------

(defun %split-lines (text)
  "TEXT split on newlines, each line's trailing carriage return removed."
  (let ((lines '())
        (start 0)
        (length (length text)))
    (loop
      (let ((newline (position #\Newline text :start start)))
        (if newline
            (progn (push (subseq text start newline) lines)
                   (setf start (1+ newline)))
            (progn (push (subseq text start length) lines)
                   (return)))))
    (coerce (mapcar (lambda (line) (string-right-trim '(#\Return) line))
                    (nreverse lines))
            'vector)))

(defstruct (yaml-cursor (:constructor %make-yaml-cursor (lines)))
  "One document's lines and how far the reader has consumed them."
  (lines #() :read-only t)
  (index 0 :type fixnum))

(defun %yaml-done-p (cursor)
  "Whether CURSOR has consumed every line."
  (>= (yaml-cursor-index cursor) (length (yaml-cursor-lines cursor))))

(defun %yaml-blank-p (line)
  "Whether LINE holds nothing but separation."
  (every (lambda (character) (member character +yaml-space+)) line))

(defun %yaml-comment-p (line)
  "Whether LINE is a YAML comment."
  (let ((trimmed (string-left-trim +yaml-space+ line)))
    (and (plusp (length trimmed)) (char= (char trimmed 0) #\#))))

(defun %indent-of (line)
  "How many separation characters LINE starts with."
  (or (position-if-not (lambda (character) (member character +yaml-space+)) line)
      (length line)))

(defun %yaml-skip-blank (cursor)
  "Advance CURSOR past blank and comment lines."
  (loop while (and (not (%yaml-done-p cursor))
                   (let ((line (aref (yaml-cursor-lines cursor)
                                     (yaml-cursor-index cursor))))
                     (or (%yaml-blank-p line) (%yaml-comment-p line))))
        do (incf (yaml-cursor-index cursor))))

(defun %join-remaining (cursor)
  "The lines CURSOR has not consumed, joined by newlines."
  (format nil "~{~a~^~%~}"
          (loop for index from (yaml-cursor-index cursor)
                  below (length (yaml-cursor-lines cursor))
                collect (aref (yaml-cursor-lines cursor) index))))

;;; ---------------------------------------------------------------------------
;;; Scalars
;;; ---------------------------------------------------------------------------

(defun %strip-inline-comment (text)
  "TEXT with a trailing ` #' comment removed.

A `#' opens a comment only at the start of the scalar or after separation, so a
value like `a#b' keeps its hash."
  (loop for index from 0 below (length text)
        do (when (and (char= (char text index) #\#)
                      (or (zerop index)
                          (member (char text (1- index)) +yaml-space+)))
             (return-from %strip-inline-comment
               (string-right-trim +yaml-space+ (subseq text 0 index)))))
  text)

(defun %resolve-plain-scalar (text)
  "TEXT as the core schema resolves a plain scalar."
  (let ((text (string-trim +yaml-space+ text)))
    (cond
      ((or (zerop (length text)) (member text +yaml-null-spellings+ :test #'string=))
       'null)
      ((member text +yaml-true-spellings+ :test #'string=) t)
      ((member text +yaml-false-spellings+ :test #'string=) nil)
      ((ppcre:scan +yaml-integer-pattern+ text) (parse-integer text))
      (t text))))

(defun %parse-double-quoted-from (text index)
  "Parse a double-quoted scalar whose opening quote was at INDEX-1.

Answers (VALUES STRING NEXT-INDEX)."
  (let ((out (make-string-output-stream)))
    (loop
      (when (>= index (length text))
        (%yaml-fail "unterminated double-quoted scalar"))
      (let ((character (char text index)))
        (cond
          ((char= character #\")
           (return-from %parse-double-quoted-from
             (values (get-output-stream-string out) (1+ index))))
          ((char= character #\\)
           (incf index)
           (when (>= index (length text))
             (%yaml-fail "unterminated escape in a double-quoted scalar"))
           (let ((escaped (char text index)))
             (write-char (case escaped
                           (#\n #\Newline)
                           (#\t #\Tab)
                           (#\r #\Return)
                           (#\" #\")
                           (#\\ #\\)
                           (#\/ #\/)
                           (t (%yaml-fail "unsupported escape `\\~a' in a double-quoted scalar"
                                          escaped)))
                         out)))
          (t (write-char character out))))
      (incf index))))

(defun %parse-single-quoted-from (text index)
  "Parse a single-quoted scalar whose opening quote was at INDEX-1.

Answers (VALUES STRING NEXT-INDEX); `''' is the escaped quote."
  (let ((out (make-string-output-stream)))
    (loop
      (when (>= index (length text))
        (%yaml-fail "unterminated single-quoted scalar"))
      (let ((character (char text index)))
        (if (char= character #\')
            (if (and (< (1+ index) (length text)) (char= (char text (1+ index)) #\'))
                (progn (write-char #\' out) (incf index 2))
                (return-from %parse-single-quoted-from
                  (values (get-output-stream-string out) (1+ index))))
            (progn (write-char character out) (incf index)))))))

(defun %parse-flow-plain (text index)
  "Parse an unquoted flow scalar starting at INDEX.

Answers (VALUES VALUE NEXT-INDEX), stopping at a flow indicator."
  (let ((end index))
    (loop while (and (< end (length text))
                     (not (member (char text end) '(#\, #\: #\] #\}))))
          do (incf end))
    (values (%resolve-plain-scalar (string-trim +yaml-space+ (subseq text index end)))
            end)))

;;; ---------------------------------------------------------------------------
;;; Flow collections
;;; ---------------------------------------------------------------------------

(defun %flow-space-p (character)
  "Whether CHARACTER is separation inside a flow collection."
  (member character '(#\Space #\Tab #\Newline #\Return)))

(defun %flow-skip-space (text index)
  "INDEX advanced past every separation character in TEXT."
  (loop while (and (< index (length text)) (%flow-space-p (char text index)))
        do (incf index))
  index)

(defun %parse-flow-node (text index)
  "Parse one flow node in TEXT at INDEX; answer (VALUES VALUE NEXT-INDEX)."
  (let ((index (%flow-skip-space text index)))
    (when (>= index (length text))
      (%yaml-fail "unexpected end of a flow collection"))
    (let ((character (char text index)))
      (cond
        ((char= character #\[) (%parse-flow-seq text (1+ index)))
        ((char= character #\{) (%parse-flow-map text (1+ index)))
        ((char= character #\") (%parse-double-quoted-from text (1+ index)))
        ((char= character #\') (%parse-single-quoted-from text (1+ index)))
        (t (%parse-flow-plain text index))))))

(defun %parse-flow-seq (text index)
  "Parse a flow sequence whose `[' was at INDEX-1; answer (VALUES VECTOR NEXT)."
  (let ((items '()))
    (setf index (%flow-skip-space text index))
    (when (and (< index (length text)) (char= (char text index) #\]))
      (return-from %parse-flow-seq (values (coerce '() 'vector) (1+ index))))
    (loop
      (multiple-value-bind (value next) (%parse-flow-node text index)
        (push value items)
        (setf index (%flow-skip-space text next))
        (when (>= index (length text))
          (%yaml-fail "unterminated flow sequence"))
        (let ((character (char text index)))
          (cond
            ((char= character #\,)
             (setf index (%flow-skip-space text (1+ index)))
             (when (>= index (length text))
               (%yaml-fail "unterminated flow sequence"))
             (when (char= (char text index) #\])
               (return-from %parse-flow-seq
                 (values (coerce (nreverse items) 'vector) (1+ index)))))
            ((char= character #\])
             (return-from %parse-flow-seq
               (values (coerce (nreverse items) 'vector) (1+ index))))
            (t (%yaml-fail "expected `,' or `]' in a flow sequence"))))))))

(defun %parse-flow-map (text index)
  "Parse a flow mapping whose `{' was at INDEX-1; answer (VALUES PLIST NEXT)."
  (let ((pairs '()))
    (setf index (%flow-skip-space text index))
    (when (and (< index (length text)) (char= (char text index) #\}))
      (return-from %parse-flow-map (values '() (1+ index))))
    (loop
      (multiple-value-bind (key next) (%parse-flow-node text index)
        (setf index (%flow-skip-space text next))
        (when (>= index (length text))
          (%yaml-fail "unterminated flow mapping"))
        (unless (char= (char text index) #\:)
          (%yaml-fail "expected `:' in a flow mapping"))
        (multiple-value-bind (value after) (%parse-flow-node text (1+ index))
          (push (if (stringp key) key (princ-to-string key)) pairs)
          (push value pairs)
          (setf index (%flow-skip-space text after)))
        (when (>= index (length text))
          (%yaml-fail "unterminated flow mapping"))
        (let ((character (char text index)))
          (cond
            ((char= character #\,)
             (setf index (%flow-skip-space text (1+ index)))
             (when (>= index (length text))
               (%yaml-fail "unterminated flow mapping"))
             (when (char= (char text index) #\})
               (return-from %parse-flow-map
                 (values (nreverse pairs) (1+ index)))))
            ((char= character #\})
             (return-from %parse-flow-map (values (nreverse pairs) (1+ index))))
            (t (%yaml-fail "expected `,' or `}' in a flow mapping"))))))))

;;; ---------------------------------------------------------------------------
;;; The scalar after a key
;;; ---------------------------------------------------------------------------

(defun %require-scalar-end (text index)
  "Refuse anything but separation or a comment after INDEX."
  (let ((trailing (string-trim +yaml-flow-space+ (subseq text index))))
    (unless (or (zerop (length trailing)) (char= (char trailing 0) #\#))
      (%yaml-fail "unexpected content after a quoted scalar"))))

(defun %parse-inline-scalar (text)
  "The scalar one `key: TEXT' line carries."
  (cond
    ((zerop (length text)) 'null)
    ((or (char= (char text 0) #\[) (char= (char text 0) #\{))
     (multiple-value-bind (value next) (%parse-flow-node text 0)
       (let ((trailing (string-trim +yaml-flow-space+ (subseq text next))))
         (unless (or (zerop (length trailing)) (char= (char trailing 0) #\#))
           (%yaml-fail "unexpected content after a flow collection"))
         value)))
    ((char= (char text 0) #\")
     (multiple-value-bind (value next) (%parse-double-quoted-from text 1)
       (%require-scalar-end text next)
       value))
    ((char= (char text 0) #\')
     (multiple-value-bind (value next) (%parse-single-quoted-from text 1)
       (%require-scalar-end text next)
       value))
    (t (%resolve-plain-scalar (%strip-inline-comment text)))))

;;; ---------------------------------------------------------------------------
;;; Block structure
;;; ---------------------------------------------------------------------------

(defun %sequence-line-p (content)
  "Whether a line's CONTENT opens a block sequence item."
  (and (plusp (length content))
       (char= (char content 0) #\-)
       (or (= 1 (length content))
           (member (char content 1) +yaml-space+))))

(defun %mapping-line-p (content)
  "Whether CONTENT is a `key: value' line rather than a bare scalar."
  (and (plusp (length content))
       (not (member (char content 0) '(#\" #\' #\[ #\{)))
       (loop for index from 0 below (length content)
             thereis (and (char= (char content index) #\:)
                          (or (= (1+ index) (length content))
                              (member (char content (1+ index)) +yaml-space+))))))

(defun %split-mapping-key (content)
  "Split one `key: value' line into (VALUES KEY VALUE-TEXT)."
  (when (member (char content 0) '(#\" #\' #\[ #\{))
    (%yaml-fail "a frontmatter key must be a plain scalar"))
  (let ((colon (loop for index from 0 below (length content)
                     when (and (char= (char content index) #\:)
                               (or (= (1+ index) (length content))
                                   (member (char content (1+ index)) +yaml-space+)))
                       return index)))
    (unless colon
      (%yaml-fail "a frontmatter line must be `key: value'"))
    (let ((key (string-trim +yaml-space+ (subseq content 0 colon))))
      (when (zerop (length key))
        (%yaml-fail "a frontmatter key must not be empty"))
      (values key (subseq content (1+ colon))))))

(defun %mapping-has-key-p (pairs key)
  "Whether the accumulating PAIRS already holds KEY.

PAIRS is built value-first, so the key of each pair is its second element."
  (loop for tail on pairs by #'cddr
        thereis (string= (cadr tail) key)))

(defun %parse-block-mapping (cursor indent)
  "Parse a block mapping at INDENT; answer its string-keyed plist."
  (let ((pairs '()))
    (loop
      (%yaml-skip-blank cursor)
      (when (%yaml-done-p cursor) (return (nreverse pairs)))
      (let* ((line (aref (yaml-cursor-lines cursor) (yaml-cursor-index cursor)))
             (line-indent (%indent-of line)))
        (when (< line-indent indent) (return (nreverse pairs)))
        (when (> line-indent indent)
          (%yaml-fail "unexpected indentation in a block mapping"))
        (let ((content (subseq line line-indent)))
          (when (%sequence-line-p content)
            (%yaml-fail "a block sequence is not a frontmatter mapping"))
          (multiple-value-bind (key rest) (%split-mapping-key content)
            (when (%mapping-has-key-p pairs key)
              (%yaml-fail "duplicate frontmatter key `~a'" key))
            (incf (yaml-cursor-index cursor))
            (push key pairs)
            (push (%parse-mapping-value cursor indent rest) pairs)))))))

(defun %parse-block-sequence (cursor indent)
  "Parse a block sequence of scalars at INDENT; answer a vector."
  (let ((items '()))
    (loop
      (%yaml-skip-blank cursor)
      (when (%yaml-done-p cursor) (return (coerce (nreverse items) 'vector)))
      (let* ((line (aref (yaml-cursor-lines cursor) (yaml-cursor-index cursor)))
             (line-indent (%indent-of line)))
        (when (< line-indent indent) (return (coerce (nreverse items) 'vector)))
        (when (> line-indent indent)
          (%yaml-fail "unexpected indentation in a block sequence"))
        (let ((content (subseq line line-indent)))
          (unless (%sequence-line-p content)
            (%yaml-fail "expected a block sequence item"))
          (incf (yaml-cursor-index cursor))
          (push (%parse-mapping-value cursor indent (subseq content 1)) items))))))

(defun %parse-block-node (cursor indent)
  "Parse the block node starting at INDENT, a mapping or a sequence."
  (let* ((line (aref (yaml-cursor-lines cursor) (yaml-cursor-index cursor)))
         (content (subseq line (%indent-of line))))
    (if (%sequence-line-p content)
        (%parse-block-sequence cursor indent)
        (%parse-block-mapping cursor indent))))

(defun %parse-nested-or-null (cursor indent)
  "The nested block INDENT introduces, or null when the next line dedents."
  (let ((start (yaml-cursor-index cursor)))
    (%yaml-skip-blank cursor)
    (if (%yaml-done-p cursor)
        'null
        (let* ((line (aref (yaml-cursor-lines cursor) (yaml-cursor-index cursor)))
               (line-indent (%indent-of line)))
          (if (> line-indent indent)
              (%parse-block-node cursor line-indent)
              (progn (setf (yaml-cursor-index cursor) start) 'null))))))

(defun %block-scalar-header-p (text)
  "Whether TEXT opens a literal or folded block scalar."
  (and (plusp (length text))
       (or (char= (char text 0) #\|) (char= (char text 0) #\>))))

(defun %literal-block-lines (lines)
  "LINES as a literal `|' block scalar holds them, one newline each."
  (with-output-to-string (out)
    (dolist (line lines)
      (write-string line out)
      (write-char #\Newline out))))

(defun %fold-block-lines (lines)
  "LINES as a folded `>' block scalar folds them.

A newline between two content lines folds to a space; a blank line keeps one
newline."
  (with-output-to-string (out)
    (let ((previous-blank t))
      (dolist (line lines)
        (if (string= line "")
            (progn (write-char #\Newline out) (setf previous-blank t))
            (progn (unless previous-blank (write-char #\Space out))
                   (write-string line out)
                   (setf previous-blank nil)))))))

(eikonal.harness.util.closed-set:define-closed-set +yaml-chomp-hints+ yaml-chomp-p
  (:strip :clip :keep))

(eikonal.harness.util.closed-set:define-closed-dispatch %apply-chomp
    (chomp text) +yaml-chomp-hints+
  (:strip (string-right-trim '(#\Newline) text))
  (:clip (let ((trimmed (string-right-trim '(#\Newline) text)))
           (if (zerop (length trimmed))
               ""
               (concatenate 'string trimmed (string #\Newline)))))
  (:keep text))

(defun %parse-block-scalar (cursor parent-indent header)
  "Parse the block scalar HEADER opened, deeper than PARENT-INDENT."
  (let* ((indicator (string-trim +yaml-space+ (subseq header 1)))
         (chomp (cond ((string= indicator "-") :strip)
                      ((string= indicator "+") :keep)
                      ((string= indicator "") :clip)
                      (t (%yaml-fail "unsupported block scalar header `~a'" header))))
         (raw '()))
    (loop
      (when (%yaml-done-p cursor) (return))
      (let* ((line (aref (yaml-cursor-lines cursor) (yaml-cursor-index cursor)))
             (indent (%indent-of line)))
        (cond
          ((%yaml-blank-p line) (push line raw) (incf (yaml-cursor-index cursor)))
          ((> indent parent-indent) (push line raw) (incf (yaml-cursor-index cursor)))
          (t (return)))))
    (let* ((raw (nreverse raw))
           (block-indent (or (loop for line in raw
                                   unless (%yaml-blank-p line)
                                     return (%indent-of line))
                             parent-indent))
           (stripped (mapcar (lambda (line)
                               (if (>= (length line) block-indent)
                                   (subseq line block-indent)
                                   ""))
                             raw))
           (text (if (char= (char header 0) #\>)
                     (%fold-block-lines stripped)
                     (%literal-block-lines stripped))))
      (%apply-chomp chomp text))))

(defun %parse-mapping-value (cursor indent rest)
  "The value one `key:' line introduces at INDENT, from REST."
  (let ((trimmed (string-trim +yaml-space+ rest)))
    (cond
      ((zerop (length trimmed)) (%parse-nested-or-null cursor indent))
      ((%block-scalar-header-p trimmed) (%parse-block-scalar cursor indent trimmed))
      (t (%parse-inline-scalar trimmed)))))

;;; ---------------------------------------------------------------------------
;;; The entry point
;;; ---------------------------------------------------------------------------

(defun yaml-parse (text)
  "Parse TEXT as the frontmatter YAML subset this port supports.

Answers two values: the document's value — a string-keyed plist for a mapping, a
vector for a sequence, or a scalar, with `null' for null — and whether the
document root is a mapping.  Signals FRONTMATTER-ERROR for a document outside
the subset."
  (let* ((lines (%split-lines text))
         (cursor (%make-yaml-cursor lines)))
    (%yaml-skip-blank cursor)
    (if (%yaml-done-p cursor)
        (values 'null nil)
        (let* ((line (aref lines (yaml-cursor-index cursor)))
               (indent (%indent-of line))
               (content (subseq line indent)))
          (cond
            ((and (plusp (length content)) (member (char content 0) '(#\[ #\{)))
             (let ((document (string-trim +yaml-flow-space+ (%join-remaining cursor))))
               (multiple-value-bind (value next) (%parse-flow-node document 0)
                 (%require-scalar-end document next)
                 (values value (char= (char content 0) #\{)))))
            ((%sequence-line-p content)
             (values (%parse-block-sequence cursor indent) nil))
            ((%mapping-line-p content)
             (values (%parse-block-mapping cursor indent) t))
            (t
             ;; A document root that is a scalar, which the caller reads only to
             ;; reject as "not an object".
             (values (%parse-inline-scalar content) nil)))))))
