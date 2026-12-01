;;;; parse.lisp --- Codex-style patch syntax, parsed without touching a file
;;;;
;;;; Port of `packages/fs/fs-patch/src/parse.ts', itself adapted from OpenAI
;;;; Codex rust-v0.158.0 `parser.rs' / `streaming_parser.rs'.  The parser is
;;;; pure: it reads one string and answers ordered operations whose paths stay
;;;; unresolved, and every syntax failure names the line in the ORIGINAL input,
;;;; including any heredoc wrapper or leading blank lines.
;;;;
;;;; Differences from the original:
;;;;   Operations and hunks are structs, not discriminated unions
;;;;     A CLOS struct with a `kind' slot states the same three shapes; the
;;;;     accessors are the readers a caller uses in place of property access.
;;;;   The heredoc wrapper is recognized literally
;;;;     The original tests three literal openers and a closing `EOF' suffix; the
;;;;     same three are matched here, because the port has no shell to parse.
;;;;   Lines at the wrapper boundary keep their CR
;;;;     The original strips a trailing CR from every line but the last, which is
;;;;     what its streaming parser does after joining Rust `str::lines'; the same
;;;;     rule is applied here.

(in-package #:eikonal.harness.fs.fs-patch)

;;; ---------------------------------------------------------------------------
;;; The failure
;;; ---------------------------------------------------------------------------

(define-condition patch-parse-error (error)
  ((line-number :initarg :line-number :reader patch-parse-error-line-number)
   (reason :initarg :reason :reader patch-parse-error-reason))
  (:documentation
   "A patch body that cannot be parsed, with the original input's line number.")
  (:report (lambda (condition stream)
             (format stream "Invalid patch at line ~d: ~a"
                     (patch-parse-error-line-number condition)
                     (patch-parse-error-reason condition)))))

;;; ---------------------------------------------------------------------------
;;; The syntax
;;; ---------------------------------------------------------------------------

(defstruct (patch-hunk (:constructor make-patch-hunk
                                        (&key line-number context old-lines new-lines
                                              is-end-of-file)))
  "One contiguous update: its anchor, context/removed lines, and added lines."
  (line-number 0 :read-only t)
  (context nil)
  (old-lines '())
  (new-lines '())
  (is-end-of-file nil))

(defun patch-hunk-is-end-of-file-p (hunk)
  "Whether HUNK is followed by `*** End of File' in the patch."
  (patch-hunk-is-end-of-file hunk))

(defstruct (patch-operation
            (:constructor make-patch-operation
                (&key kind path line-number (content "") move-to (hunks '()))))
  "One ordered file operation; a move is an update carrying a destination."
  (kind nil :read-only t)
  (path nil :read-only t)
  (line-number 0 :read-only t)
  (content "")
  (move-to nil)
  (hunks '()))

;;; ---------------------------------------------------------------------------
;;; Text
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page)
  :test #'equalp
  :documentation "The whitespace the original's Unicode White_Space class covers in practice.")

(defun %whitespace-char-p (character)
  (member character +whitespace+ :test #'char=))

(defun %trim (value)
  "VALUE without leading or trailing whitespace."
  (string-trim +whitespace+ value))

(defun %trim-end (value)
  "VALUE without trailing whitespace."
  (string-right-trim +whitespace+ value))

(defun %split-lines (value)
  "VALUE split on newlines, each line's trailing CR removed but the last."
  (let ((lines '())
        (start 0))
    (loop for position = (position #\Newline value :start start)
          do (push (subseq value start position) lines)
          while position
          do (setf start (1+ position)))
    (setf lines (nreverse lines))
    (let ((count (length lines)))
      (loop for line in lines
            for index from 0
            collect (if (< index (1- count))
                        (string-right-trim '(#\Return) line)
                        line)))))

(defun %leading-newline-count (value)
  "How many newlines VALUE's leading whitespace run contains."
  (let ((end (or (position-if-not #'%whitespace-char-p value) (length value))))
    (count #\Newline (subseq value 0 end))))

(defun %heredoc-wrapped-p (first last)
  "Whether FIRST and LAST are the literal heredoc wrapper the original strips."
  (and (member first '("<<EOF" "<<'EOF'" "<<\"EOF\"") :test #'string=)
       (<= 3 (length last))
       (string= "EOF" last :start2 (- (length last) 3))))

(defun %input-lines (patch)
  "PATCH as `(TEXT LINE-NUMBER)' pairs, wrapped and validated at the ends."
  (let* ((offset (%leading-newline-count patch))
         (lines (%split-lines (%trim patch)))
         ;; Number before stripping the wrapper: the reported line is the one in
         ;; the original input, wrapper lines included.
         (numbered (loop for text in lines
                         for number from (1+ offset)
                         collect (cons text number)))
         (numbered (if (and (%heredoc-wrapped-p (car (first numbered))
                                              (car (car (last numbered))))
                            (<= 4 (length numbered)))
                       (butlast (rest numbered))
                       numbered)))
    (unless numbered
      (error 'patch-parse-error :line-number 1
                                :reason "Expected '*** Begin Patch'"))
    (let ((first (first numbered))
          (last (car (last numbered))))
      (unless (string= "*** Begin Patch" (%trim (car first)))
        (error 'patch-parse-error
               :line-number (cdr first)
               :reason "Expected '*** Begin Patch'"))
      (unless (string= "*** End Patch" (%trim (car last)))
        (error 'patch-parse-error
               :line-number (cdr last)
               :reason "Expected '*** End Patch'")))
    numbered))

;;; ---------------------------------------------------------------------------
;;; Update hunks
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +begin+ "*** Begin Patch"
  :test #'equalp)
(alexandria:define-constant +end+ "*** End Patch"
  :test #'equalp)
(alexandria:define-constant +eof+ "*** End of File"
  :test #'equalp)
(alexandria:define-constant +move+ "*** Move to: "
  :test #'equalp)
(alexandria:define-constant +add+ "*** Add File: "
  :test #'equalp)
(alexandria:define-constant +delete+ "*** Delete File: "
  :test #'equalp)
(alexandria:define-constant +update+ "*** Update File: "
  :test #'equalp)

(defun %prefix-p (prefix text)
  (and (<= (length prefix) (length text))
       (string= prefix text :end2 (length prefix))))

(defun %empty-hunk-p (hunk)
  (and (null (patch-hunk-old-lines hunk))
       (null (patch-hunk-new-lines hunk))))

(defun %ensure-update (operation line-number)
  "Refuse an update that ended with no hunk, or with an empty last hunk."
  (when (and operation (eq (patch-operation-kind operation) :update))
    (let ((last (car (last (patch-operation-hunks operation)))))
      (cond
        ((null last)
         (error 'patch-parse-error
                :line-number (patch-operation-line-number operation)
                :reason (format nil "Update for '~a' requires at least one hunk"
                                (patch-operation-path operation))))
        ((%empty-hunk-p last)
         (error 'patch-parse-error
                :line-number line-number
                :reason "Update hunk must contain context, added, or removed lines"))))))

(defun %read-update (operation text line-number)
  "Read one update-body line into OPERATION."
  (let* ((trimmed (%trim-end text))
         (hunks (patch-operation-hunks operation))
         (previous (car (last hunks)))
         (marker (or (string= trimmed "@@") (%prefix-p "@@ " trimmed))))
    (when (and previous (patch-hunk-is-end-of-file-p previous))
      (cond
        ((string= trimmed "") (return-from %read-update nil))
        ((not marker)
         (error 'patch-parse-error
                :line-number line-number
                :reason "Expected '@@' after '*** End of File'"))))
    (when (and (null previous)
               (null (patch-operation-move-to operation))
               (%prefix-p +move+ trimmed))
      (setf (patch-operation-move-to operation) (subseq trimmed (length +move+)))
      (return-from %read-update nil))
    (cond
      (marker
       (when (and previous (%empty-hunk-p previous))
         (error 'patch-parse-error
                :line-number line-number
                :reason "Update hunk must contain context, added, or removed lines"))
       (let ((hunk (make-patch-hunk :line-number line-number)))
         (when (%prefix-p "@@ " trimmed)
           (setf (patch-hunk-context hunk) (subseq trimmed 3)))
         (setf (patch-operation-hunks operation)
               (append hunks (list hunk)))))
      ((string= trimmed +eof+)
       (when previous
         (when (%empty-hunk-p previous)
           (error 'patch-parse-error
                  :line-number line-number
                  :reason "Update hunk must contain context, added, or removed lines"))
         (setf (patch-hunk-is-end-of-file previous) t)))
      (t
       (let ((prefix (and (plusp (length text)) (char text 0))))
         (when (and (plusp (length text))
                    (not (member prefix '(#\Space #\+ #\-) :test #'char=)))
           (error 'patch-parse-error
                  :line-number line-number
                  :reason "Expected a context (' '), added ('+'), removed ('-') line, or '@@'"))
         (let* ((hunk (or previous (make-patch-hunk :line-number line-number)))
                (content (subseq text 1)))
           (unless previous
             (setf (patch-operation-hunks operation)
                   (append hunks (list hunk))))
           (cond
             ((and prefix (char= prefix #\+))
              (setf (patch-hunk-new-lines hunk)
                    (append (patch-hunk-new-lines hunk) (list content))))
             ((and prefix (char= prefix #\-))
              (setf (patch-hunk-old-lines hunk)
                    (append (patch-hunk-old-lines hunk) (list content))))
             (t
              (setf (patch-hunk-old-lines hunk)
                    (append (patch-hunk-old-lines hunk) (list content)))
              (setf (patch-hunk-new-lines hunk)
                    (append (patch-hunk-new-lines hunk) (list content))))))))))
  nil)

;;; ---------------------------------------------------------------------------
;;; The entry point
;;; ---------------------------------------------------------------------------

(defun parse-patch (patch)
  "Parse PATCH into ordered operations without reading or modifying a file.

Answers a list of PATCH-OPERATION.  A malformed body signals PATCH-PARSE-ERROR
naming the original input's line.  An empty patch answers the empty list."
  (let* ((lines (%input-lines patch))
         (operations '())
         (ended nil)
         (count (length lines))
         (last-index (1- count)))
    (loop for (text . number) in (rest lines)
          for index from 1
          for is-last = (= index last-index)
          for operation = (car (last operations))
          for header = (if (and operation
                                 (eq (patch-operation-kind operation) :update)
                                 (not is-last))
                           (%trim-end text)
                           (%trim text))
          do (cond
               ((and ended (not is-last))
                (unless (string= (%trim text) "")
                  (error 'patch-parse-error
                         :line-number number
                         :reason "Unexpected content after '*** End Patch'")))
               ((string= header +end+)
                (%ensure-update operation number)
                (setf ended t))
               ((%prefix-p +add+ header)
                (%ensure-update operation number)
                (setf operations
                      (append operations
                              (list (make-patch-operation
                                     :kind :add
                                     :path (subseq header (length +add+))
                                     :line-number number
                                     :content "")))))
               ((%prefix-p +delete+ header)
                (%ensure-update operation number)
                (setf operations
                      (append operations
                              (list (make-patch-operation
                                     :kind :delete
                                     :path (subseq header (length +delete+))
                                     :line-number number)))))
               ((%prefix-p +update+ header)
                (%ensure-update operation number)
                (setf operations
                      (append operations
                              (list (make-patch-operation
                                     :kind :update
                                     :path (subseq header (length +update+))
                                     :line-number number)))))
               ((and (null operations) (%prefix-p "*** Environment ID:" header))
                (error 'patch-parse-error
                       :line-number number
                       :reason "Environment ID headers are unsupported; the caller selects the filesystem provider"))
               ((and operation (eq (patch-operation-kind operation) :add)
                     (plusp (length text)) (char= (char text 0) #\+))
                (setf (patch-operation-content operation)
                      (concatenate 'string (patch-operation-content operation)
                                   (subseq text 1) (string #\Newline))))
               ((and operation (eq (patch-operation-kind operation) :update))
                (%read-update operation text number))
               (t
                (error 'patch-parse-error
                       :line-number number
                       :reason "Expected an Add File, Delete File, or Update File header; added content must start with +"))))
    operations))
