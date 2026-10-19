;;;; archive.lisp --- the exported log text and its archive paths
;;;;
;;;; Port of the pure half of `packages/session-query/session-log-export/src/archive.ts':
;;;; the canonical JSONL text of one session, the archive's filename, and the entry paths
;;;; its attachments land under.
;;;;
;;;; Differences from the original:
;;;;   Text is composed from the port's JSON writer
;;;;     `SERIALIZE-SESSION-LOG' builds the header line with its members in the original's
;;;;     order (a canonical log is compared byte for byte), then one line per event.
;;;;   Paths are strings throughout
;;;;     The archive is built by the caller; what is stated here is only how an entry is
;;;;     named, which is where an untrusted id or filename could otherwise escape.

(in-package #:eikonal.harness.session.session-log-export)

(defparameter +session-log-compression-level+ 6
  "The default deflate level of one exported archive.")

(defparameter +session-log-filename+
  (eikonal.harness.session.session-format:session-format-log-filename
   eikonal.harness.core.session:+session-format-version+)
  "The canonical base filename of every exported session log.")

(defparameter +media-type-extensions+
  '(("image/png" . "png") ("image/jpeg" . "jpg")
    ("image/webp" . "webp") ("image/gif" . "gif"))
  "The zip extension of each accepted raster media type.")

(defun %header-line (header)
  "HEADER as the canonical JSONL header object, members in the original's order.

`delegationDepth' is always written: the physical header requires it, so an omitted
top-level depth is 0 rather than absent."
  (let ((object (list "type" "session"
                      "version" (getf header :version)
                      "id" (getf header :id)
                      "createdAt" (getf header :created-at))))
    (when (getf header :cwd)
      (setf object (append object (list "cwd" (getf header :cwd)))))
    (when (getf header :parent-session)
      (setf object (append object (list "parentSession" (getf header :parent-session)))))
    (setf object (append object (list "isSeeded" (and (getf header :is-seeded) t))))
    (when (getf header :origin)
      (setf object (append object (list "origin" (getf header :origin)))))
    (setf object (append object (list "delegationDepth"
                                      (or (getf header :delegation-depth) 0))))
    (when (getf header :agent-preset)
      (setf object (append object (list "agentPreset" (getf header :agent-preset)))))
    object))

(defun serialize-session-log (header events)
  "HEADER and EVENTS as canonical JSONL text: the header line, one line per event, newline.

The trailing newline is part of the format: a log without it is a truncated log, and the
reader refuses it rather than guessing."
  (let ((lines (list (eikonal.harness.util.json:json-stringify (%header-line header)))))
    (dolist (event (coerce events 'list))
      (setf lines (append lines (list (eikonal.harness.util.json:json-stringify event)))))
    (format nil "~{~a~%~}" lines)))

(defun safe-session-id-segment (id)
  "ID reduced to one filesystem-safe path segment.

Session ids are host-minted, but the type allows any non-empty string, so `../`, dot
segments, and separators are neutralized before they can shape an archive entry.  Two
distinct ids may collapse onto one segment; host-minted UUIDs never do."
  (let ((out (make-string-output-stream)))
    (loop for character across (if (stringp id) id "")
          do (if (or (alphanumericp character) (char= character #\-) (char= character #\_))
                 (write-char character out)
                 (write-char #\_ out)))
    (get-output-stream-string out)))

(defun session-log-zip-filename (session-id)
  "The export archive's filename for SESSION-ID."
  (format nil "dsh-session-~a.zip" (safe-session-id-segment session-id)))

(defun media-entry-path (ref)
  "The archive path of one image reference: content-addressed by its attachment id."
  (let ((extension (cdr (assoc (getf ref :media-type) +media-type-extensions+
                               :test #'equal))))
    (unless extension
      (error "unsupported media type ~s" (getf ref :media-type)))
    (format nil "media/~a.~a" (getf ref :attachment-id) extension)))

(defun %safe-file-name (name)
  "NAME with separators and control characters replaced, never a dot segment."
  (let ((out (make-string-output-stream)))
    (loop for character across (if (stringp name) name "")
          do (if (or (char= character #\\) (char= character #\/)
                     (< (char-code character) 32)
                     (= (char-code character) 127))
                 (write-char #\_ out)
                 (write-char character out)))
    (let ((safe (get-output-stream-string out)))
      (if (or (equal safe ".") (equal safe "..") (equal safe "")) "file" safe))))

(defun file-entry-path (ref)
  "The archive path of one stored file reference: digest-prefixed, name preserved."
  (let* ((digest (if (and (>= (length (getf ref :attachment-id)) 7)
                          (equal (subseq (getf ref :attachment-id) 0 7) "sha256:"))
                     (subseq (getf ref :attachment-id) 7)
                     (getf ref :attachment-id)))
         (name (%safe-file-name (getf ref :name))))
    (format nil "files/~a/~a/~a" (subseq digest 0 2) digest name)))
