;;;; snippet.lisp --- the excerpt a search result carries
;;;;
;;;; Port of `makeSnippet' / `normalizeMarkedText' / `normalizeQuery' in
;;;; `packages/session-query/session-query-sqlite/src/query.ts'.  FTS5 marks a match with two
;;;; reserved noncharacters; the host turns the marked document into a short plain-text excerpt
;;;; centered on the first match, and normalizes the caller's query the same way every time so a
;;;; fingerprint of it is stable.
;;;;
;;;; Differences from the original:
;;;;   A character is a Lisp character
;;;;     JavaScript iterates UTF-16 code units and `Array.from' regroups them; this port works in
;;;;     characters throughout, which is what the original's regrouping is for.
;;;;   Counts are characters
;;;;     MAX-CHARS bounds the excerpt in characters, as the original documents.

(in-package #:eikonal.harness.session-query.session-query-sqlite)

(defun %whitespace-p (character)
  (member character '(#\Space #\Tab #\Newline #\Return #\Page #\Linefeed) :test #'char=))

(defun normalize-marked-text (marked-text)
  "MARKED-TEXT split into `(:text CLEAN :match-start N)'.

The highlight markers are removed, every run of whitespace becomes one space (so a document's
wrapping never makes an excerpt look ragged), and MATCH-START is where the first match began in the
cleaned text.  No marker means the match starts at zero."
  (let ((characters '())
        (match-start nil)
        (start-marker (char +fts-highlight-start+ 0))
        (end-marker (char +fts-highlight-end+ 0)))
    (loop for character across marked-text
          do (cond
               ((char= character start-marker)
                (unless match-start (setf match-start (length characters))))
               ((char= character end-marker) nil)
               ((%whitespace-p character)
                (when (and characters (not (char= (first characters) #\Space)))
                  (push #\Space characters)))
               (t (push character characters))))
    (let ((text (coerce (nreverse characters) 'string)))
      ;; A trailing space is an artifact of the document's final newline.
      (when (and (plusp (length text)) (char= (char text (1- (length text))) #\Space))
        (setf text (subseq text 0 (1- (length text)))))
      (list :text text :match-start (or match-start 0)))))

(defun make-snippet (marked-text max-chars)
  "MARKED-TEXT as a plain-text excerpt no longer than MAX-CHARS characters.

The window is centered on the first match — a third of the budget before it — and an ellipsis marks
each side that was cut.  The original's narrowing rules are kept exactly, including the case where
the match sits near the end and the window slides left to keep it visible."
  (destructuring-bind (&key text match-start) (normalize-marked-text marked-text)
    (let ((characters (coerce text 'vector))
          (length (length text)))
      (when (<= length max-chars)
        (return-from make-snippet text))
      (when (= max-chars 1)
        (return-from make-snippet "…"))
      (let* ((matched-index (min match-start (1- length)))
             (start (max 0 (- matched-index (floor max-chars 3))))
             (prefix (if (plusp start) "…" ""))
             (suffix "…")
             (content-length (- max-chars (length prefix) (length suffix))))
        (when (< content-length 1)
          (setf start matched-index
                suffix ""
                content-length (- max-chars (length prefix) (length suffix))))
        (when (and (plusp content-length)
                   (>= matched-index (+ start content-length)))
          (setf start (1+ (- matched-index content-length))))
        (let ((end (min length (+ start content-length))))
          (when (= end length)
            (setf suffix ""
                  content-length (- max-chars (length prefix))
                  start (max 0 (- end content-length))))
          (setf end (min length (+ start content-length)))
          (format nil "~a~a~a" prefix (subseq text start end) suffix))))))

(defun normalize-query (value)
  "VALUE as the one query spelling the index and its cursor fingerprints use.

Whitespace is trimmed and collapsed, and the reserved markers are mapped out, so two requests that
differ only in spacing search and fingerprint identically."
  (unless (stringp value)
    (%fail "SESSION_QUERY_INVALID_QUERY" "session-search query must be text"))
  (let ((query (string-trim '(#\Space #\Tab #\Newline #\Return #\Page) value)))
    (setf query (with-output-to-string (out)
                  (loop with previous-space = nil
                        for character across query
                        do (if (%whitespace-p character)
                               (unless previous-space
                                 (write-char #\Space out)
                                 (setf previous-space t))
                               (progn (write-char character out)
                                      (setf previous-space nil))))))
    (when (zerop (length query))
      (%fail "SESSION_QUERY_INVALID_QUERY"
             "session-search query must contain non-whitespace text"))
    (when (find #\Null query)
      (%fail "SESSION_QUERY_INVALID_QUERY" "session-search query must not contain NUL"))
    (sanitize-fts-text query)))
