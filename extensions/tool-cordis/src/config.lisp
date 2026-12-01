;;;; config.lisp --- the live-config inspection query
;;;;
;;;; Port of the query half of `packages/extensions/tool-cordis/src/config.ts': the
;;;; model-supplied fields of `Config.listConfigs`, the status a live entry reports, and
;;;; the page the directory answers.
;;;;
;;;; Differences from the original:
;;;;   The tree is supplied as facts
;;;;     The original walks a Loader's entries.  `CONFIG-STATUS' takes the four facts a
;;;;     status depends on — a carrier subtree, a disposed fiber, a disabled entry, and
;;;;     the fiber's Config — so the classification is testable without a Loader.
;;;;   A listing is a plist
;;;;     `(:id … :patch-id … :name … :status …)' is the JSON object the tool answers.

(in-package #:eikonal.harness.extensions.tool-cordis)

(alexandria:define-constant +default-config-limit+ 25
  :test #'equalp
  :documentation "The page size a query gets without stating one.")

(alexandria:define-constant +max-config-limit+ 100
  :test #'equalp
  :documentation "The largest page a query may ask for.")

(alexandria:define-constant +config-statuses+ '(:schema :absent :unsupported :tree :inactive)
  :test #'equalp
  :documentation "Every status an entry reports.

`:schema' is a native Schemastery Config; `:absent' runs without one; `:unsupported' has a
non-native Config; `:tree' is a Loader carrier whose config is a child list; `:inactive'
was disabled, never imported, or disposed.")

(defun %query-string (value name)
  "VALUE validated as a non-empty query string, or NIL when it was not stated."
  (cond
    ((null value) nil)
    ((not (stringp value))
     (error "~a must be a non-empty string" name))
    ((zerop (length value))
     (error "~a must be a non-empty string" name))
    (t value)))

(defun parse-config-query (input)
  "INPUT validated as one inspect query.

`entry' selects one entry; otherwise `name' filters the directory and `offset'/`limit'
page it.  A malformed field is refused with the field's own message, because the model
wrote it."
  (let* ((fields (if (and (consp input) (keywordp (first input))) input '()))
         (offset (or (getf fields :offset) 0))
         (limit (or (getf fields :limit) +default-config-limit+)))
    (unless (and (integerp offset) (not (minusp offset)))
      (error "offset must be a non-negative integer"))
    (unless (and (integerp limit) (<= 1 limit +max-config-limit+))
      (error "limit must be an integer from 1 to ~a" +max-config-limit+))
    (list :entry (%query-string (getf fields :entry) "entry")
          :name (%query-string (getf fields :name) "name")
          :offset offset
          :limit limit)))

(defun config-status (subgroup-p subtree-p fiber-uid disabled-p config)
  "The status one live entry reports, in the order the original judges it.

A carrier comes first because its config is a child list; an entry with no live fiber
is inactive; then a missing Config is absent, and a non-native one unsupported."
  (cond
    ((or subgroup-p subtree-p) :tree)
    ((or (null fiber-uid) disabled-p) :inactive)
    ((null config) :absent)
    ((eq config :native) :schema)
    (t :unsupported)))

(defun page-config-listings (listings query)
  "One directory page of LISTINGS for QUERY.

LISTINGS is `(:id … :patch-id … :name … :status …)' plists in tree order.  A `name'
filter is exact.  The answer carries `:total' and `:next-offset', which is NIL on the
last page — the model pages by passing it back."
  (let* ((name (getf query :name))
         (matching (if name
                       (remove-if-not (lambda (listing)
                                        (equal (getf listing :name) name))
                                      listings)
                       listings))
         (offset (getf query :offset))
         (page (if (>= offset (length matching))
                   '()
                   (let ((end (min (+ offset (getf query :limit)) (length matching))))
                     (subseq matching offset end))))
         (end (+ offset (length page))))
    (list :entries page
          :total (length matching)
          :next-offset (if (< end (length matching)) end nil))))

(defun unknown-entry-message (entry)
  "The refusal an inspect query for an absent Entry ID answers."
  (format nil "unknown entry id ~s" entry))
