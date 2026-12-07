;;;; presentation.lisp --- result-time search-card presentation for grep and glob
;;;;
;;;; Port of `fs/tool-fs-search/src/presentation.ts'.  Both tools land on one
;;;; `card: search' render intent with two shape-discriminated variants: grep
;;;; projects its matches grouped by file, glob a flat path list.  This module owns
;;;; the value→presentationMeta projection each tool declares and the defensive
;;;; meta→view narrowing each tool's presentResult reads back on replay.
;;;;
;;;; A second, independent cap bounds the JSON meta itself, so a broad search's
;;;; retained matches cannot serialize unbounded into the durable session log.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The meta is a JSON object keyed by wire strings
;;;;     `SearchMeta' is persisted JSON, so its keys and its `shape' value are the
;;;;     wire spellings (`"matches"', `"paths"') and are read with JSON-OBJECT-FIELD.
;;;;   The view is a keyword-keyed plist
;;;;     `SearchResultView' is an in-memory UI value, so its keys and its enum
;;;;     values are keywords here, the reading EIKONAL.HARNESS.SHELL.TOOL-BASH settled on.
;;;;   `RetainedPage' is a structural plist subset
;;;;     The original's `Pick<RetainedItems, 'items'|'truncated'|'seen'>' is a
;;;;     plist with those three keys, satisfied by both the retainer's outcome and
;;;;     glob's sampled page.

(in-package #:eikonal.harness.native.tool-fs-search)

;;; ---------------------------------------------------------------------------
;;; Grouping one file's matches
;;; ---------------------------------------------------------------------------

(defun group-matches-by-file (matches)
  "Group flat MATCHES by file, in first-seen order, into the by-file meta shape.

Answers a vector of `(\"path\" PATH \"matches\" #((\"lineNumber\" N \"line\" L) …))'."
  (let ((by-file (make-hash-table :test #'equal))
        (order '()))
    (loop for match across (coerce matches 'vector)
          for path = (grep-match-path match)
          for entry = (list "lineNumber" (grep-match-line-number match)
                            "line" (grep-match-line match))
          do (let ((cell (gethash path by-file)))
               (if cell
                   ;; The cdr holds this file's entries newest-first; reversed on
                   ;; the way out so they read in output order.
                   (setf (cdr cell) (cons entry (cdr cell)))
                   (progn
                     (setf (gethash path by-file) (cons path (list entry)))
                     (push path order)))))
    (coerce (loop for path in (nreverse order)
                  collect (list "path" path
                                "matches" (coerce (nreverse (cdr (gethash path by-file)))
                                                  'vector)))
            'vector)))

;;; ---------------------------------------------------------------------------
;;; The serialized byte cap
;;; ---------------------------------------------------------------------------

(defun %meta-bytes (meta)
  "The serialized UTF-8 byte size of META."
  (%utf8-length (json-stringify meta)))

(defun cap-meta-bytes (meta max-meta-bytes)
  "Drop trailing groups/paths until META serializes within MAX-META-BYTES.

Marks the result truncated when anything was dropped; `total' is preserved.  A
single item too large to fit on its own is kept: the invariant is a bounded payload
wherever droppable, never an empty card that hides a real result."
  (if (<= (%meta-bytes meta) max-meta-bytes)
      meta
      (let ((total (json-object-field meta "total")))
        (if (equal (json-object-field meta "shape") "matches")
            (let ((files (coerce (json-object-field meta "files") 'list)))
              (loop while (and (> (length files) 1)
                               (> (%meta-bytes (list "shape" "matches"
                                                     "files" (coerce files 'vector)
                                                     "truncated" t
                                                     "total" total))
                                  max-meta-bytes))
                    do (setf files (butlast files)))
              (list "shape" "matches" "files" (coerce files 'vector)
                    "truncated" t "total" total))
            (let ((paths (coerce (json-object-field meta "paths") 'list)))
              (loop while (and (> (length paths) 1)
                               (> (%meta-bytes (list "shape" "paths"
                                                     "paths" (coerce paths 'vector)
                                                     "truncated" t
                                                     "total" total))
                                  max-meta-bytes))
                    do (setf paths (butlast paths)))
              (list "shape" "paths" "paths" (coerce paths 'vector)
                    "truncated" t "total" total))))))

;;; ---------------------------------------------------------------------------
;;; The two projections
;;; ---------------------------------------------------------------------------

(defun grep-search-meta (retained max-meta-bytes)
  "Project the retained grep matches into the `matches'-shaped search metadata."
  (cap-meta-bytes
   (list "shape" "matches"
         "files" (group-matches-by-file (retained-items-items retained))
         "truncated" (retained-items-truncated retained)
         "total" (retained-items-seen retained))
   max-meta-bytes))

(defun glob-search-meta (retained max-meta-bytes)
  "Project the retained glob paths into the `paths'-shaped search metadata."
  (cap-meta-bytes
   (list "shape" "paths"
         "paths" (retained-items-items retained)
         "truncated" (retained-items-truncated retained)
         "total" (retained-items-seen retained))
   max-meta-bytes))

;;; ---------------------------------------------------------------------------
;;; Defensive narrowing from opaque meta
;;; ---------------------------------------------------------------------------

(defun %plain-json-array-p (value)
  "Whether VALUE is a general vector, this model's JSON array."
  (and (vectorp value) (eq (array-element-type value) t)))

(defun %search-line-match-p (value)
  "Whether VALUE is a valid line-match meta object (`lineNumber' number, `line' string)."
  (and (consp value)
       (json-object-p value)
       (let ((number (json-object-field value "lineNumber"))
             (line (json-object-field value "line")))
         (and (numberp number) (stringp line)))))

(defun %search-file-matches-p (value)
  "Whether VALUE is a valid file-matches meta object."
  (and (consp value)
       (json-object-p value)
       (let ((path (json-object-field value "path"))
             (matches (json-object-field value "matches")))
         (and (stringp path)
              (%plain-json-array-p matches)
              (every #'%search-line-match-p matches)))))

(defun %search-paths-p (paths)
  "Whether PATHS is a general vector of strings."
  (and (%plain-json-array-p paths) (every #'stringp paths)))

(defun search-view-from-meta (meta)
  "Narrow opaque live or replayed result META to a search card view, or NIL.

Malformed metadata answers NIL so a presenter falls back to the generic card
instead of throwing during replay of an older or hand-edited log.  A zero-result
meta narrows to a valid empty card."
  (when (and (consp meta) (json-object-p meta))
    (multiple-value-bind (truncated truncated-present) (json-object-field meta "truncated")
      (multiple-value-bind (total total-present) (json-object-field meta "total")
        (when (and truncated-present (or (eq truncated t) (null truncated))
                   total-present (numberp total))
          (let ((shape (json-object-field meta "shape")))
            (cond
              ((equal shape "matches")
               (let ((files (json-object-field meta "files")))
                 (when (and (%plain-json-array-p files) (every #'%search-file-matches-p files))
                   (list :card :search :shape :matches :files files
                         :truncated truncated :total total))))
              ((equal shape "paths")
               (let ((paths (json-object-field meta "paths")))
                 (when (%search-paths-p paths)
                   (list :card :search :shape :paths :paths paths
                         :truncated truncated :total total))))
              (t nil))))))))
