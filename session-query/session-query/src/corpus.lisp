;;;; corpus.lisp --- the live-preferred logical corpus
;;;;
;;;; Port of the pure decisions in `packages/session-query/session-query/src/corpus.ts'
;;;; and `sources.ts': how the live registry and the persistence backend combine into one
;;;; ordered corpus, how a batch projection keeps its requested order, and which header
;;;; differences mean two observations are not the same source.
;;;;
;;;; Differences from the original:
;;;;   The seams are arguments
;;;;     The original resolves persistence through Cordis and awaits it.  Here the live
;;;;     snapshots and the persisted snapshots are values a caller supplies, so the merge,
;;;;     the ordering, and the conflict rules can be tested without a session registry.
;;;;   A record is a plist
;;;;     `(:header (:id … :created-at …) :live B :persisted B [:format-status :current|
;;;;     :migration-required])' — `SessionRecord' with its two availability flags.

(in-package #:eikonal.harness.session-query.session-query)

(defun session-record-less-p (a b)
  "The corpus order: newest first, ties broken by id.

The original compares `createdAt' descending and then `localeCompare' on the id, which is
a total order — two records therefore never compare equal, and a listing is deterministic."
  (let ((left (getf (getf a :header) :created-at))
        (right (getf (getf b :header) :created-at)))
    (if (/= left right)
        (> left right)
        (string< (getf (getf a :header) :id) (getf (getf b :header) :id)))))

(defun merge-corpus (live-snapshots persisted-snapshots)
  "The logical corpus, live records taking precedence over persisted ones.

LIVE-SNAPSHOTS and PERSISTED-SNAPSHOTS are lists of
`(:header … [:format-status …])'.  An id in both is one record with both flags set and
the **live** header — the live session is the authority on its own header, and the
persisted one may lag by a flush."
  (let ((records (make-hash-table :test #'equal))
        (order '()))
    (dolist (snapshot persisted-snapshots)
      (let ((id (getf (getf snapshot :header) :id)))
        (unless (gethash id records)
          (setf (gethash id records)
                (append (list :header (getf snapshot :header) :live nil :persisted t)
                        ;; A persisted-only record keeps the format status the backend
                        ;; reported; a live one is current by definition.
                        (when (getf snapshot :format-status)
                          (list :format-status (getf snapshot :format-status))))
                order (append order (list id))))))
    (dolist (snapshot live-snapshots)
      (let* ((id (getf (getf snapshot :header) :id))
             (existing (gethash id records)))
        (if existing
            (setf (getf existing :header) (getf snapshot :header)
                  (getf existing :live) t
                  (getf existing :format-status) :current
                  (gethash id records) existing)
            (progn
              (setf (gethash id records)
                    (list :header (getf snapshot :header) :live t :persisted nil
                          :format-status :current)
                    order (append order (list id)))))))
    (sort (loop for id in order collect (gethash id records))
          #'session-record-less-p)))

(defun ordered-projection-results (ids results)
  "RESULTS ordered as IDS asks, one entry per id.

RESULTS is an alist id → `(:status :fulfilled :value …)' or `(:status :rejected :reason …)'.
A batch projection must answer in the caller's order, not in completion order: a caller
zipping ids with results would otherwise pair the wrong session with the wrong value."
  (loop for id in ids
        collect (or (cdr (assoc id results :test #'equal))
                    (list :status :rejected :reason "missing projection result"))))

(defun session-not-found (session-id)
  "The failure an exact read of a missing SESSION-ID answers."
  (error 'session-query-error
         :code "SESSION_QUERY_SESSION_NOT_FOUND"
         :message-text (format nil "session ~s not found" session-id)))

(defun assert-session-headers-compatible (a b)
  "Refuse two observations that cannot be the same logical source.

The id alone does not identify a source: two sessions written at the same instant with
the same parent can share nothing but their ids, so the immutable header fields are what a
conflict is judged on.  `delegationDepth' is compared with its default, so an absent one
and a stated zero agree."
  (flet ((depth (header) (or (getf header :delegation-depth) 0)))
    (unless (and (equal (getf a :id) (getf b :id))
                 (equal (getf a :created-at) (getf b :created-at))
                 (equal (getf a :cwd) (getf b :cwd))
                 (equal (getf a :parent-session) (getf b :parent-session))
                 (equal (getf a :is-seeded) (getf b :is-seeded))
                 (= (depth a) (depth b)))
      (error 'session-query-error
             :code "SESSION_QUERY_SOURCE_CONFLICT"
             :message-text (format nil "session source headers conflict for session ~s"
                                   (getf a :id))))))
