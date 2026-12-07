;;;; presentation.lisp --- the search-card presentation layer
;;;;
;;;; Port of `tests/presentation.spec.ts': the canonical value → presentationMeta
;;;; projections and the defensive meta → view narrowing.  These pin the by-file
;;;; grouping, the truncated/total honesty over already-retained input, the
;;;; serialized-meta byte cap, and the malformed-metadata fallback.

(in-package #:eikonal.harness.native.tool-fs-search/tests)

(in-suite fs-search-suite)

(defparameter +wide+ 1000000
  "A byte cap large enough that no case here is meta-capped.")

(defun match (path line-number line)
  "One canonical match object."
  (make-grep-match path line-number line))

;;; ---------------------------------------------------------------------------
;;; groupMatchesByFile
;;; ---------------------------------------------------------------------------

(test group-matches-by-file-keeps-first-seen-file-order-and-line-fields-only
  (is (same (vector (list "path" "b.ts"
                           "matches" (vector (list "lineNumber" 2 "line" "x")
                                             (list "lineNumber" 5 "line" "z")))
                     (list "path" "a.ts"
                           "matches" (vector (list "lineNumber" 1 "line" "y"))))
             (group-matches-by-file
              (vector (match "b.ts" 2 "x")
                      (match "a.ts" 1 "y")
                      (match "b.ts" 5 "z")))))
  (is (same (vector) (group-matches-by-file (vector)))))

;;; ---------------------------------------------------------------------------
;;; grepSearchMeta
;;; ---------------------------------------------------------------------------

(test grep-search-meta-projects-grouped-matches-with-total-and-false-truncation
  (is (same (list "shape" "matches"
                   "files" (vector (list "path" "a.ts"
                                         "matches" (vector (list "lineNumber" 1 "line" "one")
                                                           (list "lineNumber" 2 "line" "two"))))
                   "truncated" nil
                   "total" 2)
             (grep-search-meta
              (retain-grep-matches (vector (match "a.ts" 1 "one")
                                           (match "a.ts" 2 "two"))
                                   10 2000)
              +wide+))))

(test grep-search-meta-reports-pre-cap-total-and-truncation
  (is (same (list "shape" "matches"
                   "files" (vector (list "path" "a.ts"
                                         "matches" (vector (list "lineNumber" 1 "line" "one")
                                                           (list "lineNumber" 2 "line" "two"))))
                   "truncated" t
                   "total" 3)
             (grep-search-meta
              (retain-grep-matches (vector (match "a.ts" 1 "one")
                                           (match "a.ts" 2 "two")
                                           (match "b.ts" 3 "three"))
                                   2 2000)
              +wide+))))

(test grep-search-meta-carries-the-per-line-preview-budget
  (let ((meta (grep-search-meta
               (retain-grep-matches (vector (match "a.txt" 1 "aéaéaéaé")) 10 7)
               +wide+)))
    (is (same "aéaéa (line truncated)"
               (field (aref (field (aref (field meta "files") 0) "matches") 0)
                      "line")))))

(test grep-search-meta-drops-trailing-groups-until-the-serialized-meta-fits
  (let* ((retained (retain-grep-matches
                    (vector (match "a.ts" 1 (make-string 60 :initial-element #\x))
                            (match "b.ts" 2 (make-string 60 :initial-element #\y))
                            (match "c.ts" 3 (make-string 60 :initial-element #\z)))
                    10 2000))
         (meta (grep-search-meta retained 260)))
    (is (same "matches" (field meta "shape")))
    (is (eq t (field meta "truncated")))
    (is (= 3 (field meta "total")))
    (is (< (length (field meta "files")) 3))
    (is (<= (length (sb-ext:string-to-octets (json-stringify meta)
                                             :external-format :utf-8))
            260))))

(test grep-search-meta-keeps-a-single-oversized-group
  (let ((meta (grep-search-meta
               (retain-grep-matches
                (vector (match "a.ts" 1 (make-string 500 :initial-element #\x)))
                10 2000)
               50)))
    (is (same "matches" (field meta "shape")))
    (is (= 1 (length (field meta "files"))))
    (is (eq t (field meta "truncated")))))

;;; ---------------------------------------------------------------------------
;;; globSearchMeta
;;; ---------------------------------------------------------------------------

(test glob-search-meta-projects-the-path-list-with-total-and-false-truncation
  (is (same (list "shape" "paths" "paths" (vector "a.ts" "b.ts")
                   "truncated" nil "total" 2)
             (glob-search-meta (retain-glob-paths (vector "a.ts" "b.ts") 10) +wide+))))

(test glob-search-meta-reports-pre-cap-total-and-truncation
  (is (same (list "shape" "paths" "paths" (vector "a.ts" "b.ts")
                   "truncated" t "total" 3)
             (glob-search-meta (retain-glob-paths (vector "a.ts" "b.ts" "c.ts") 2)
                               +wide+))))

(test glob-search-meta-drops-trailing-paths-until-the-serialized-meta-fits
  (let* ((retained (retain-glob-paths
                    (vector (concatenate 'string (make-string 100 :initial-element #\a) ".ts")
                            (concatenate 'string (make-string 100 :initial-element #\b) ".ts")
                            (concatenate 'string (make-string 100 :initial-element #\c) ".ts"))
                    10))
         (meta (glob-search-meta retained 180)))
    (is (same "paths" (field meta "shape")))
    (is (eq t (field meta "truncated")))
    (is (= 3 (field meta "total")))
    (is (< (length (field meta "paths")) 3))
    (is (<= (length (sb-ext:string-to-octets (json-stringify meta)
                                             :external-format :utf-8))
            180))))

;;; ---------------------------------------------------------------------------
;;; searchViewFromMeta
;;; ---------------------------------------------------------------------------

(test search-view-from-meta-narrows-a-matches-payload
  (is (same (list :card :search :shape :matches
                   :files (vector (list "path" "a.ts"
                                        "matches" (vector (list "lineNumber" 1 "line" "x"))))
                   :truncated t :total 5)
             (search-view-from-meta
              (list "shape" "matches"
                    "files" (vector (list "path" "a.ts"
                                          "matches" (vector (list "lineNumber" 1 "line" "x"))))
                    "truncated" t "total" 5)))))

(test search-view-from-meta-narrows-a-paths-payload
  (is (same (list :card :search :shape :paths :paths (vector "a.ts" "b.ts")
                   :truncated nil :total 2)
             (search-view-from-meta
              (list "shape" "paths" "paths" (vector "a.ts" "b.ts")
                    "truncated" nil "total" 2)))))

(test search-view-from-meta-narrows-a-zero-result-payload
  (is (same (list :card :search :shape :matches :files (vector) :truncated nil :total 0)
             (search-view-from-meta
              (list "shape" "matches" "files" (vector) "truncated" nil "total" 0))))
  (is (same (list :card :search :shape :paths :paths (vector) :truncated nil :total 0)
             (search-view-from-meta
              (list "shape" "paths" "paths" (vector) "truncated" nil "total" 0)))))

(test search-view-from-meta-rejects-absent-non-object-and-array-meta
  (is (null (search-view-from-meta nil)))
  (is (null (search-view-from-meta "nope")))
  (is (null (search-view-from-meta (vector)))))

(test search-view-from-meta-rejects-missing-or-mistyped-truncated-or-total
  (is (null (search-view-from-meta (list "shape" "paths" "paths" (vector) "total" 0))))
  (is (null (search-view-from-meta (list "shape" "paths" "paths" (vector)
                                         "truncated" "no" "total" 0))))
  (is (null (search-view-from-meta (list "shape" "paths" "paths" (vector)
                                         "truncated" nil))))
  (is (null (search-view-from-meta (list "shape" "paths" "paths" (vector)
                                         "truncated" nil "total" "0")))))

(test search-view-from-meta-rejects-unknown-or-missing-shape
  (is (null (search-view-from-meta (list "shape" "other" "truncated" nil "total" 0))))
  (is (null (search-view-from-meta (list "truncated" nil "total" 0)))))

(test search-view-from-meta-rejects-a-malformed-files-array
  (let ((base (list "shape" "matches" "truncated" nil "total" 1)))
    (is (null (search-view-from-meta (list* "files" "x" base))))
    (is (null (search-view-from-meta (list* "files" (vector nil) base))))
    (is (null (search-view-from-meta (list* "files" (vector "x") base))))
    (is (null (search-view-from-meta (list* "files" (vector (vector)) base))))
    (is (null (search-view-from-meta
               (list* "files" (vector (list "path" 1 "matches" (vector))) base))))
    (is (null (search-view-from-meta
               (list* "files" (vector (list "path" "a" "matches" "x")) base))))
    (is (null (search-view-from-meta
               (list* "files" (vector (list "path" "a" "matches" (vector nil))) base))))
    (is (null (search-view-from-meta
               (list* "files" (vector (list "path" "a"
                                            "matches" (vector (list "lineNumber" "1" "line" "x"))))
                      base))))
    (is (null (search-view-from-meta
               (list* "files" (vector (list "path" "a"
                                            "matches" (vector (list "lineNumber" 1 "line" 2))))
                      base))))))

(test search-view-from-meta-rejects-a-paths-payload-with-a-non-vector-or-non-string-paths
  (let ((base (list "shape" "paths" "truncated" nil "total" 1)))
    (is (null (search-view-from-meta (list* "paths" "x" base))))
    (is (null (search-view-from-meta (list* "paths" (vector 1) base))))))
