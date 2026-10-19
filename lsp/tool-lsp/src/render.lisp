;;;; render.lisp --- the LSP tool's arguments and its rendered results
;;;;
;;;; Port of `packages/lsp/tool-lsp/src/render.ts': the model's arguments validated into the seam's
;;;; zero-based position, locations grouped by file and bounded twice (by count, then by characters),
;;;; and a hover bounded by characters.  The two bounds are different promises: `maxLocations' keeps a
;;;; wide result readable, `maxResultChars' keeps any result inside the tool's budget, and both say how
;;;; much they dropped.
;;;;
;;;; Differences from the original:
;;;;   A `file:' URI is resolved by its path
;;;;     The original URL-decodes and carries a Windows-drive heuristic.  This port takes the URI's
;;;;     path part (percent-decoded), compares it against the workspace path at a segment boundary, and
;;;;     answers `.' for the workspace itself; a non-`file:' or malformed URI stays verbatim, which is
;;;;     the property that matters — the tool never invents a display path it cannot justify.

(in-package #:eikonal.harness.lsp.tool-lsp)

(defparameter +lsp-operations+
  '("goToDefinition" "findReferences" "goToImplementation" "hover")
  "The operations the tool accepts, in the order its refusals list them.")

(defun %fail (format-control &rest arguments)
  (error "~a" (apply #'format nil format-control arguments)))

(defun %one-based (name value)
  (unless (and (integerp value) (plusp value))
    (%fail "~a must be a positive integer (one-based)" name))
  value)

(defun parse-lsp-args (args)
  "ARGS validated into `(:operation … :file-path … :position (:line N :character N))'.

The model counts from one; the seam and the protocol count from zero.  Converting here — once, at the
boundary — is what keeps every later layer from having to remember which it holds."
  (unless (and (consp args) (stringp (first args)))
    (%fail "LSP tool arguments must be an object"))
  (let ((operation (eikonal.harness.util.json:json-object-field args "operation"))
        (file-path (eikonal.harness.util.json:json-object-field args "file_path"))
        (line (eikonal.harness.util.json:json-object-field args "line"))
        (character (eikonal.harness.util.json:json-object-field args "character")))
    (unless (member operation +lsp-operations+ :test #'equal)
      (%fail "operation must be one of ~{~a~^, ~}" +lsp-operations+))
    (unless (and (stringp file-path)
                 (plusp (length (string-trim '(#\Space #\Tab) file-path))))
      (%fail "file_path must be a non-empty string"))
    (list :operation operation
          :file-path file-path
          :position (list :line (1- (%one-based "line" line))
                          :character (1- (%one-based "character" character))))))

(defun bound-result (text max-chars label)
  "TEXT bounded by MAX-CHARS, with the truncation notice counted inside the budget.

A notice that is itself longer than the budget is cut: the cap is a promise about the whole result,
so the note about dropping text cannot be the thing that breaks it."
  (if (<= (length text) max-chars)
      text
      (let ((notice (format nil "~%… ~a truncated (limit ~a characters)." label max-chars)))
        (if (>= (length notice) max-chars)
            (subseq notice 0 max-chars)
            (concatenate 'string (subseq text 0 (- max-chars (length notice))) notice)))))

(defun %percent-decode (text)
  (with-output-to-string (out)
    (loop with index = 0
          while (< index (length text))
          do (let ((character (char text index)))
               (if (and (char= character #\%)
                        (<= (+ index 3) (length text))
                        (every (lambda (character) (digit-char-p character 16))
                               (subseq text (1+ index) (+ index 3))))
                   (progn (write-char (code-char (parse-integer text :start (1+ index)
                                                               :end (+ index 3) :radix 16)) out)
                          (incf index 3))
                   (progn (write-char character out) (incf index)))))))

(defun %uri-path (uri)
  "URI's decoded path when URI is a `file:' URI, else NIL."
  (when (and (stringp uri) (>= (length uri) 5) (string-equal "file:" (subseq uri 0 5)))
    (let* ((rest (subseq uri 5))
           ;; `file://host/path' names a host; this port only resolves hostless and localhost URIs.
           (rest (cond
                   ((and (>= (length rest) 2) (string= "//" (subseq rest 0 2)))
                    (let* ((after (subseq rest 2))
                           (slash (position #\/ after)))
                      (if slash
                          (subseq after slash)
                          "/")))
                   (t rest))))
      ;; A `file:' URI's path is absolute; anything else is malformed and stays verbatim.
      (when (and (plusp (length rest)) (char= (char rest 0) #\/))
        (%percent-decode rest)))))

(defun %segments (path)
  (remove "" (uiop:split-string path :separator '(#\/)) :test #'equal))

(defun render-uri (uri workspace-uri)
  "URI as a display path: workspace-relative inside the workspace, absolute outside it, verbatim when
it is not a resolvable `file:' URI.

Display only: reads and edits use the exact URI, so a cosmetic difference here cannot make the tool
touch the wrong file."
  (let ((target (%uri-path uri))
        (workspace (%uri-path workspace-uri)))
    (unless (and target workspace)
      (return-from render-uri uri))
    (let ((target-segments (%segments target))
          (workspace-segments (%segments workspace)))
      (unless (and (<= (length workspace-segments) (length target-segments))
                   (equal workspace-segments
                          (subseq target-segments 0 (length workspace-segments))))
        (return-from render-uri target))
      (let ((relative (subseq target-segments (length workspace-segments))))
        (if (null relative)
            "."
            (format nil "~{~a~^/~}" relative))))))

(defun format-locations (locations workspace-uri max-locations max-result-chars)
  "LOCATIONS rendered as one `path:line:character' line each, grouped by file.

The count cap drops the tail and says how many were omitted; the character cap is applied to the
whole rendering afterwards, so both notices survive only if they fit."
  (when (null locations)
    (return-from format-locations (bound-result "No results." max-result-chars "locations")))
  (let* ((shown (subseq locations 0 (min (length locations) max-locations)))
         (omitted (- (length locations) (length shown)))
         (order '())
         (groups (make-hash-table :test #'equal)))
    (dolist (location shown)
      (let* ((path (render-uri (getf location :uri) workspace-uri))
             (start (getf (getf location :range) :start))
             ;; Back to one-based for the model, which is how it will type the position next.
             (entry (format nil "~a:~a:~a" path
                            (1+ (getf start :line)) (1+ (getf start :character)))))
        (unless (gethash path groups)
          (push path order))
        (setf (gethash path groups) (append (gethash path groups) (list entry)))))
    ;; Collect by pushing and reverse once: appending each entry to the tail is quadratic in the
    ;; number of locations, and a file with many hits is the ordinary case for a references query.
    (let ((lines '()))
      (dolist (path (nreverse order))
        (dolist (entry (gethash path groups))
          (push entry lines)))
      (when (plusp omitted)
        (push (format nil "… ~a more location~:[~;s~] omitted (limit ~a)."
                      omitted (/= omitted 1) max-locations)
              lines))
      (bound-result (format nil "~{~a~^~%~}" (nreverse lines)) max-result-chars "locations"))))

(defun format-hover (hover max-result-chars)
  "HOVER rendered, or the distinct no-hover line."
  (bound-result (if hover (getf hover :contents) "No hover information.")
                max-result-chars "hover"))
