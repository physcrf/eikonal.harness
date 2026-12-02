;;;; documents.lisp --- surface-aware event records and search documents
;;;;
;;;; Port of `packages/session-query/session-query/src/documents.ts': one raw log projected
;;;; twice — as lightweight records carrying each event's surface, and as first-party
;;;; searchable documents with that surface and the extracted text.
;;;;
;;;; Differences from the original:
;;;;   The fold is the port's own
;;;;     `FOLD-SURFACE' (EIKONAL.HARNESS.CORE.SESSION) answers `:NODES' and `:REPLACEMENTS' exactly as
;;;;     the original's does, so this port replays the same fold instead of a second one.
;;;;   The surface table is built from its parts
;;;;     `SURFACE-BY-SEQ' takes the nodes and replacements, which makes the classification
;;;;     testable without a whole log; `BUILD-SESSION-EVENT-RECORDS' is the wrapper that
;;;;     folds first.

(in-package #:eikonal.harness.session-query.session-query)

(defun surface-by-seq (nodes replacements)
  "A hash table from event sequence to `:CURRENT' or `:SHADOWED'.

NODES are the current surface sequence numbers; REPLACEMENTS each carry the sequences
their operation actually removed.  An event in neither is `:LOG-ONLY' — it is in the log
but never reached the model."
  (let ((table (make-hash-table :test #'eql)))
    (loop for seq across (or nodes #()) do (setf (gethash seq table) :current))
    (dolist (replacement replacements)
      (dolist (seq (getf replacement :shadowed-seqs))
        (setf (gethash seq table) :shadowed)))
    table))

(defun %surface-of (table seq)
  (or (gethash seq table) :log-only))

(defun classify-surface (session-events)
  "SESSION-EVENTS folded and classified, answering the sequence → surface table.

A log the fold cannot replay is a corrupt surface, not an empty one: the query would
otherwise report every event as log-only, which reads as \"nothing was ever shown\"."
  (let ((folded (handler-case (eikonal.harness.native.session:fold-surface session-events)
                  (error (condition)
                    (error 'session-query-error
                           :code "SESSION_QUERY_INVALID_SURFACE"
                           :message-text (format nil "invalid session surface: ~a"
                                                 condition))))))
    (surface-by-seq (eikonal.harness.native.session:surface-fold-nodes folded)
                    (eikonal.harness.native.session:surface-fold-replacements folded))))

(defun build-session-event-records (session-id session-events)
  "One record per event of SESSION-EVENTS, in ascending sequence order.

A record is `(:session-id … :seq … :type … :time … :surface …)'; it carries no text, which
is what makes it cheap to page through a whole log."
  (let ((table (classify-surface session-events)))
    (loop for event across session-events
          collect (list :session-id session-id
                        :seq (getf event :seq)
                        :type (getf event :type)
                        :time (getf event :time)
                        :surface (%surface-of table (getf event :seq))))))

(defun build-session-event-search-documents (session-id session-events)
  "The first-party searchable documents of SESSION-EVENTS, in sequence order.

An event that contributes no text is omitted — a structural boundary that happened to be
in the log is not a search result."
  (let ((table (classify-surface session-events))
        (documents '()))
    (loop for event across session-events
          for text = (extract-session-event-text event)
          unless (zerop (length text))
            do (push (list :session-id session-id
                           :seq (getf event :seq)
                           :type (getf event :type)
                           :time (getf event :time)
                           :surface (%surface-of table (getf event :seq))
                           :text text)
                     documents))
    (nreverse documents)))
