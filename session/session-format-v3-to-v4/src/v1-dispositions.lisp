;;;; dispositions.lisp --- the frozen released-v2 event inventory
;;;;
;;;; Port of packages/session/session-format-v1-to-v2/src/dispositions.ts.
;;;;
;;;; The second released generation keeps the v0 inventory whole and replaces
;;;; four entries.  `assistant/chunk' is gone — an attempt's chunks are embedded
;;;; in a `stream' member and the top-level row is dropped — and `assistant/
;;;; attempt', `assistant/message', `session-log-deepseek/delivery-accepted', and
;;;; `session/end-seed' are restated with the members the v2 writer emits.  The
;;;; table is the whole vocabulary of the second generation: a type absent from
;;;; it is one this format never wrote.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The table is an alist and a lookup function
;;;;     See the sibling `dispositions.lisp' for why: the filter that builds the
;;;;     replacement entries walks the v0 table in insertion order, which a plist
;;;;     would not preserve.  The order here is that filtered order followed by
;;;;     the four replacement entries, which is the order the object spread
;;;;     produces upstream.
;;;;   Keys are event-type keywords, not strings
;;;;     An event type is a keyword throughout this port, so the keys and the
;;;;     membership test are keywords and EQ.
;;;;   The sorted inventory sorts by code unit, not by collation
;;;;     Upstream sorts with `localeCompare(right, "en")'; this port uses plain
;;;;     STRING< on the symbol names, the same deviation the sibling records and
;;;;     for the same reason — no caller depends on the difference.

(in-package #:eikonal.harness.session.session-format-v1-to-v2)

(alexandria:define-constant +released-v2-replaced-event-types+ '(:assistant/chunk
    :assistant/message
    :session-log-deepseek/delivery-accepted
    :session/end-seed)
  :test #'equalp
  :documentation "The v0 entries the second generation restates, which its retained table drops.")

(defparameter +released-v2-event-dispositions+
  (append
   (loop for (type . disposition) in +released-v0-event-dispositions+
         unless (member type +released-v2-replaced-event-types+ :test #'eq)
           collect (cons type disposition))
   (list (cons :assistant/attempt
               (define-released-payload-disposition '(:turn :step :stream)))
         (cons :assistant/message
               (define-released-payload-disposition '(:turn :step :message :stream)
                                                    '(:usage :interrupted)))
         (cons :session-log-deepseek/delivery-accepted
               (define-released-payload-disposition '(:session-id :through-seq)
                                                    '(:session-format-version)))
         (cons :session/end-seed
               (define-released-payload-disposition nil '(:inherited)))))
  "The frozen released-v2 event and payload-member inventory.

Every listed member is preserved by the v2 writer.  A member named in a
disposition's OPAQUE list stays lossless JSON with no nested Session-sequence
interpretation, exactly as in the first generation.")

(defun released-v2-event-disposition (type)
  "The disposition of event TYPE, or NIL when the released v2 format never wrote it."
  (cdr (assoc type +released-v2-event-dispositions+ :test #'eq)))

(defparameter +released-v2-event-types+
  (coerce (sort (mapcar #'car +released-v2-event-dispositions+) #'string< :key #'symbol-name)
          'vector)
  "Stable sorted released-v2 event inventory, as a vector of type keywords.

See the file header for why this sorts by code unit rather than by collation.")
