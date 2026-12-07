;;;; read-render.lisp --- pure read presentation
;;;;
;;;; Port of `fs/tool-fs/src/read-render.ts'.  Turn provider-decoded text into a
;;;; bounded, line-numbered window and a model-facing envelope.  Chunk scanning
;;;; caps the current line, so even one newline-free giant line cannot grow memory
;;;; without bound.  The consumer applies its defaults and caps before calling.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A chunk stream is a general vector
;;;;     `buildWindow' takes `AsyncIterable | Iterable<string>'; there is no
;;;;     asynchrony here, so it takes the vector of decoded chunks the filesystem
;;;;     seam's STREAM-TEXT answers.  The one code path still serves whole-file
;;;;     and streamed reads.
;;;;   `Buffer.byteLength(line, "utf8")' is SB-EXT:STRING-TO-OCTETS
;;;;     The byte accounting a byte cap needs, spelled the way this port's
;;;;     sibling SEARCH-CORE spells it.
;;;;   The language map is an EQUAL hash table
;;;;     `Object.hasOwn(LANG_BY_EXTENSION, ext)' exists upstream so a filename
;;;;     whose extension is an `Object.prototype' key maps to no language; a hash
;;;;     table has no prototype chain, so a missing key is simply absent.
;;;;   A read window's meta is a string-keyed plist
;;;;     `FsReadMeta' is persisted JSON, so its keys stay the wire spellings and
;;;;     its `lines' entries are `("number" N "text" T)' plists.
;;;;   The load-time cap assertions live in index.lisp
;;;;     Upstream's `read-render.ts' owns the two default constants and nothing
;;;;     else; the four assertions are the plugin's, so they stay there.

(in-package #:eikonal.harness.native.tool-fs)

;;; ---------------------------------------------------------------------------
;;; The default caps
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +read-max-line-length+ 2000
  :test #'equalp
  :documentation "Default maximum characters returned for a single line (the `readMaxLineLength'
config).")

(defparameter +read-max-bytes+ (* 50 1024)
  "Default maximum bytes returned for selected file lines (the `readMaxBytes'
config).")

;;; ---------------------------------------------------------------------------
;;; Window accumulation
;;; ---------------------------------------------------------------------------

(defstruct (window-accumulator (:constructor %make-accumulator))
  "The running window state: the returned lines and the scan's totals."
  (lines '())
  (total-lines 0)
  (output-bytes 0)
  (truncated-by-bytes nil))

(defun %truncate-line (line max-line-length)
  "LINE when it fits, else its prefix plus the truncation suffix."
  (if (> (length line) max-line-length)
      (concatenate 'string
                   (subseq line 0 max-line-length)
                   (format nil "... (line truncated to ~d chars)" max-line-length))
      line))

(defun %line-byte-size (line current-line-count)
  "LINE's UTF-8 byte size, plus the separating newline once output exists."
  (+ (length (sb-ext:string-to-octets line :external-format :utf-8))
     (if (plusp current-line-count) 1 0)))

(defun %consume-line (accumulator raw-line request)
  "Count RAW-LINE and keep it when the window still selects it."
  (incf (window-accumulator-total-lines accumulator))
  (let ((total (window-accumulator-total-lines accumulator)))
    (when (or (window-accumulator-truncated-by-bytes accumulator)
              (< total (getf request :offset))
              (>= (length (window-accumulator-lines accumulator))
                  (getf request :limit)))
      (return-from %consume-line nil))
    (let* ((text (%truncate-line raw-line (getf request :max-line-length)))
           (bytes (%line-byte-size text
                                   (length (window-accumulator-lines accumulator)))))
      (when (> (+ (window-accumulator-output-bytes accumulator) bytes)
               (getf request :max-bytes))
        (setf (window-accumulator-truncated-by-bytes accumulator) t)
        (return-from %consume-line nil))
      (incf (window-accumulator-output-bytes accumulator) bytes)
      (setf (window-accumulator-lines accumulator)
            (cons (list "number" total "text" text)
                  (window-accumulator-lines accumulator))))))

(defun %strip-carriage-return (line)
  "LINE without one trailing carriage return, the original's CRLF stripping."
  (if (and (plusp (length line)) (char= (char line (1- (length line))) #\Return))
      (subseq line 0 (1- (length line)))
      line))

(defun %finish-window (accumulator request display-path)
  "The window result, refusing an offset past end of file."
  (let ((total (window-accumulator-total-lines accumulator))
        (offset (getf request :offset)))
    (when (and (not (window-accumulator-truncated-by-bytes accumulator))
               (> offset total)
               (not (and (zerop total) (= offset 1))))
      (error (make-fs-error
              (format nil "offset ~d is out of range for \"~a\" (~d lines)"
                      offset display-path total)
              +fs-not-found-code+)))
    (list :lines (coerce (nreverse (window-accumulator-lines accumulator)) 'vector)
          :total-lines total
          :truncated-by-bytes (window-accumulator-truncated-by-bytes accumulator))))

(defun build-window (chunks request display-path)
  "Build one window from CHUNKS, enforcing the line and byte caps.

CHUNKS is a general vector of decoded text chunks in file order; chunk
boundaries carry no meaning.  REQUEST is the resolved window plist `(:offset
:limit :max-line-length :max-bytes)'; the caller has already applied its
defaults and caps.  DISPLAY-PATH is the caller-facing path used in the
offset-out-of-range error.

Scans to an exact total line count while keeping only the selected window, and
signals FS_NOT_FOUND when the requested offset is past EOF.  Answers
`(:lines … :total-lines N :truncated-by-bytes BOOL)'."
  (let* ((accumulator (%make-accumulator))
         ;; One char past the truncation point is enough to prove a line overflows.
         (line-buffer-cap (1+ (getf request :max-line-length)))
         (line-buffer ""))
    (labels ((append-to-line-buffer (segment)
               (when (< (length line-buffer) line-buffer-cap)
                 (setf line-buffer (concatenate 'string line-buffer segment))
                 (when (> (length line-buffer) line-buffer-cap)
                   (setf line-buffer (subseq line-buffer 0 line-buffer-cap)))))
             (flush-line ()
               (%consume-line accumulator (%strip-carriage-return line-buffer) request)
               (setf line-buffer "")))
      (loop for chunk across chunks
            do (let ((start 0))
                 (loop for newline = (position #\Newline chunk :start start)
                       while newline
                       do (append-to-line-buffer (subseq chunk start newline))
                          (flush-line)
                          (setf start (1+ newline)))
                 (append-to-line-buffer (subseq chunk start))))
      (when (plusp (length line-buffer))
        (flush-line)))
    (%finish-window accumulator request display-path)))

;;; ---------------------------------------------------------------------------
;;; The model-facing envelope
;;; ---------------------------------------------------------------------------

(defun format-read-output (display-path outcome)
  "Format OUTCOME as one OpenCode-style line-numbered text block body.

DISPLAY-PATH is the backend-resolved path rendered in the envelope's `<path>'
element; OUTCOME is the windowed read, a plist of `:offset ', `:lines',
`:total-lines', and an optional `:truncated-by-bytes'."
  (let* ((lines (coerce (getf outcome :lines) 'list))
         (offset (getf outcome :offset))
         (total-lines (getf outcome :total-lines))
         (end-line (if lines (json-object-field (car (last lines)) "number")
                       (max 0 (1- offset))))
         (footer (cond
                   ((getf outcome :truncated-by-bytes)
                    (format nil "(Output capped. Showing lines ~d-~d. Use offset=~d to continue.)"
                            offset end-line (1+ end-line)))
                   ((< end-line total-lines)
                    (format nil "(Showing lines ~d-~d of ~d. Use offset=~d to continue.)"
                            offset end-line total-lines (1+ end-line)))
                   (t (format nil "(End of file - total ~d lines)" total-lines))))
         (body (if lines
                   (concatenate 'string
                                (format nil "~{~a~^~%~}"
                                        (mapcar (lambda (line)
                                                  (format nil "~d: ~a"
                                                          (json-object-field line "number")
                                                          (json-object-field line "text")))
                                                lines))
                                (format nil "~%~%~a" footer))
                   footer)))
    (format nil "<path>~a</path>~%<type>file</type>~%<content>~%~a~%</content>"
            display-path body)))

;;; ---------------------------------------------------------------------------
;;; The language hint
;;; ---------------------------------------------------------------------------

(defparameter +lang-by-extension+
  (let ((table (make-hash-table :test #'equal)))
    (dolist (entry '(("ts" . "ts") ("tsx" . "tsx") ("mts" . "ts") ("cts" . "ts")
                     ("js" . "js") ("jsx" . "jsx") ("mjs" . "js") ("cjs" . "js")
                     ("json" . "json") ("jsonc" . "json")
                     ("py" . "py") ("rb" . "rb") ("go" . "go") ("rs" . "rs")
                     ("java" . "java")
                     ("c" . "c") ("h" . "c") ("cc" . "cpp") ("cpp" . "cpp")
                     ("hpp" . "cpp") ("cxx" . "cpp")
                     ("cs" . "cs") ("kt" . "kotlin") ("swift" . "swift")
                     ("php" . "php")
                     ("sh" . "sh") ("bash" . "sh") ("zsh" . "sh")
                     ("yaml" . "yaml") ("yml" . "yaml") ("toml" . "toml")
                     ("ini" . "ini")
                     ("md" . "md") ("markdown" . "md") ("mdx" . "mdx")
                     ("html" . "html") ("htm" . "html") ("css" . "css")
                     ("scss" . "scss") ("less" . "less")
                     ("sql" . "sql") ("xml" . "xml") ("lua" . "lua")))
      (setf (gethash (car entry) table) (cdr entry)))
    table)
  "Lowercased file-extension to syntax-highlighting language hint.

A hash table rather than the original's object literal: `Object.hasOwn' is the
own-property lookup that keeps an extension named `constructor' from resolving to
an inherited member, and a Common Lisp hash table has no inherited members.")

(defun lang-from-path (path)
  "Derive a syntax-highlighting language hint from PATH's file extension.

Pure and case-insensitive on the extension; a dotfile with no extension
(`.gitignore') and an unknown extension both answer NIL."
  (let* ((slash (max (or (position #\/ path :from-end t) -1)
                     (or (position #\\ path :from-end t) -1)))
         (base (subseq path (1+ slash)))
         (dot (position #\. base :from-end t)))
    ;; A leading dot is a dotfile (no extension), not an empty extension.
    (when (and dot (plusp dot))
      (gethash (string-downcase (subseq base (1+ dot))) +lang-by-extension+))))

;;; ---------------------------------------------------------------------------
;;; Defensive narrowing from opaque persisted meta
;;; ---------------------------------------------------------------------------

(defun %plain-json-array-p (value)
  "Whether VALUE is a general vector, this model's JSON array."
  (and (vectorp value) (eq (array-element-type value) t)))

(defun %file-text-line-p (value)
  "Whether VALUE is a valid read-meta line (a 1-based integer and a string)."
  (and (consp value)
       (json-object-p value)
       (let ((number (json-object-field value "number"))
             (text (json-object-field value "text")))
         (and (integerp number) (plusp number) (stringp text)))))

(defun read-meta-from-meta (meta)
  "Narrow opaque live or replayed result META to a structured read window, or NIL.

Malformed metadata answers NIL so presentation can fall back to the generic text
card instead of throwing during replay.  Beyond shape, the semantic contract of a
read window is enforced against replayed JSON that is well-typed but out of
range: `offset' must be a 1-based integer, `totalLines' a non-negative integer,
each line number a 1-based integer no less than `offset' and strictly increasing,
and no line number may exceed `totalLines'."
  (when (and (consp meta) (json-object-p meta))
    (let ((path (json-object-field meta "path"))
          (offset (json-object-field meta "offset"))
          (lines (json-object-field meta "lines"))
          (total-lines (json-object-field meta "totalLines"))
          (lang (json-object-field meta "lang")))
      (when (and (stringp path)
                 (integerp offset) (>= offset 1)
                 (integerp total-lines) (>= total-lines 0)
                 (%plain-json-array-p lines)
                 (every #'%file-text-line-p lines)
                 (or (null lang) (stringp lang)))
        (let ((previous (1- offset))
              (ok t))
          (loop for line across lines
                do (let ((number (json-object-field line "number")))
                     (unless (and (> number previous) (<= number total-lines))
                       (setf ok nil)
                       (return))
                     (setf previous number)))
          (when ok
            (append (list "path" path "offset" offset "lines" lines
                          "totalLines" total-lines)
                    (when (stringp lang) (list "lang" lang)))))))))
