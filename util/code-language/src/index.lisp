;;;; index.lisp --- one extension table shared by code surfaces and the read card
;;;;
;;;; Port of packages/util/code-language/src/index.ts.
;;;;
;;;; LANGUAGE-FOR-PATH answers the canonical highlighting language for a path, and
;;;; READ-LANG-HINT-FOR-PATH projects the short id the Host read card persists over
;;;; the same table.  The table itself lives in `table.lisp', generated from the
;;;; original's literals.
;;;;
;;;; Differences from the original:
;;;;
;;;;   No Map-vs-object hazard remains, but the table is still a hash table
;;;;     The original builds a `Map' so a filename such as `foo.constructor' cannot
;;;;     reach `Object.prototype'.  Here the lookup is an EQUAL hash table, which
;;;;     cannot reach anything a caller did not put in it either; the property is
;;;;     structural rather than a runtime defence to reproduce.
;;;;
;;;;   Undefined is NIL
;;;;     Both functions answer NIL where the original answers `undefined'.  A
;;;;     language id and a persisted hint are never NIL, so callers test the
;;;;     answer itself.
;;;;
;;;;   The extension list is a vector, not a readonly array
;;;;     +CODE-HIGHLIGHT-EXTENSIONS+ is the same ordered vector every call
;;;;     answers, which is what the original's frozen exported array amounts to;
;;;;     a caller that mutates it changes the table for everyone, so it is
;;;;     documented as read-only.

(in-package #:eikonal.harness.util.code-language)

;;; ---------------------------------------------------------------------------
;;; Extension extraction
;;; ---------------------------------------------------------------------------

(defun extension-for-path (path)
  "The lowercase suffix of PATH's final segment after its last dot, or NIL.

Both separators are recognized, so a Windows path resolves like a POSIX one.  A
leading dot is still the separator, which is why `.env' answers \"env\"; a
trailing dot answers the empty string and therefore misses the table.  An
extensionless final segment answers NIL."
  (let* ((slash (max (or (position #\/ path :from-end t) -1)
                     (or (position #\\ path :from-end t) -1)))
         (base (subseq path (1+ slash)))
         (dot (position #\. base :from-end t)))
    (when dot
      (string-downcase (subseq base (1+ dot))))))

;;; ---------------------------------------------------------------------------
;;; The two projections
;;; ---------------------------------------------------------------------------

(defun language-for-path (path)
  "The canonical syntax-highlighting language id for PATH, or NIL.

The extension is matched case-insensitively.  An unlisted dotfile
(`.gitignore'), an absent extension, a trailing dot, an unknown suffix, and a
filename whose suffix happens to name a JavaScript `Object.prototype' member all
answer NIL, which every consumer renders as plain text."
  (let ((extension (extension-for-path path)))
    (and extension (gethash extension +extension->language+))))

(defun read-lang-hint-for-path (path)
  "The Host read card's persisted `lang' hint for PATH, or NIL.

The value is the language's short name, except where +READ-LANG-BY-EXTENSION+
fixes the suffix itself (`tsx', `jsx', `tf', `tfvars', `gradle') because a
recorded session already holds that spelling.  An unrecognized suffix answers
NIL, so the card renders as plain text."
  (let* ((extension (extension-for-path path))
         (language (and extension (gethash extension +extension->language+))))
    (when language
      (or (cdr (assoc extension +read-lang-by-extension+ :test #'equal))
          (cdr (assoc language +short-by-language+ :test #'equal))))))
