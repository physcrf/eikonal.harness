;;;; content.lisp --- MCP result blocks projected into harness content
;;;;
;;;; Port of `projectContent' / `extractText' / `imageDiagnostic' in
;;;; `packages/mcp/mcp-client/src/tools.ts': an untrusted server's `content' array becomes
;;;; the ordered blocks the model sees, and anything this bridge cannot show becomes a
;;;; diagnostic that says why rather than a silently dropped block.
;;;;
;;;; Differences from the original:
;;;;   A block is a string-keyed plist
;;;;     MCP is JSON, so its objects keep their wire member names (`"type"', `"text"',
;;;;     `"mimeType"', …) and are read with `JSON-OBJECT-FIELD'.  A projected block is the
;;;;     harness's own `(:type :text :text "…")'.
;;;;   The image projector is a seam
;;;;     The original admits images into durable attachments, which is storage work.  Here
;;;;     `PROJECT-MCP-CONTENT' takes an `:IMAGE' function; the default projects the same
;;;;     diagnostic text the original uses when an image is not admitted.

(in-package #:eikonal.harness.native.mcp-client)

(defun image-diagnostic (block reason)
  "The text an unavailable image BLOCK is projected as."
  (format nil "[image unavailable: ~a; ~a; raw image data remains available to programmatic callers]"
          (or (eikonal.harness.util.json:json-object-field block "mimeType") "unknown media type")
          reason))

(defun %json-record-p (value)
  "Whether VALUE is a JSON object."
  (and (consp value) (stringp (first value))))

(defun project-mcp-content (content tool-name &key image)
  "CONTENT projected into ordered harness blocks.

Text-like runs are coalesced into one text block and split again where an image sits, so
the model reads the server's order.  Every block this bridge cannot show becomes a
diagnostic naming the reason — a dropped block would tell the model the server said
nothing."
  (let ((projected '())
        (pending '()))
    (flet ((flush ()
             (when pending
               (push (list :type :text :text (format nil "~{~a~^~%~}" (nreverse pending)))
                     projected)
               (setf pending '()))))
      (loop for index from 0 below (length content)
            for value = (aref content index)
            do (cond
                 ((not (%json-record-p value))
                  (push "[unsupported MCP content block: expected an object]" pending))
                 (t
                  (let ((type (eikonal.harness.util.json:json-object-field value "type")))
                    (cond
                      ((equal type "text")
                       (when (eikonal.harness.util.json:json-object-field value "text")
                         (push (eikonal.harness.util.json:json-object-field value "text") pending)))
                      ((equal type "image")
                       (flush)
                       (push (if image
                                 (funcall image value index)
                                 (list :type :text
                                       :text (image-diagnostic
                                              value
                                              "this result was not admitted to durable model context")))
                             projected))
                      ((equal type "resource_link")
                       (let ((name (eikonal.harness.util.json:json-object-field value "name"))
                             (uri (eikonal.harness.util.json:json-object-field value "uri")))
                         (push (if (and name uri)
                                   (format nil "Resource link: ~a (~a)" name uri)
                                   "[resource link unavailable: the MCP block is missing its name or URI]")
                               pending)))
                      ((equal type "audio")
                       (push (format nil "[audio result unsupported: ~a; raw audio data remains available to programmatic callers]"
                                     (or (eikonal.harness.util.json:json-object-field value "mimeType")
                                         "unknown media type"))
                             pending))
                      ((equal type "resource")
                       (push "[embedded resource unsupported; raw resource data remains available to programmatic callers]"
                             pending))
                      (t (push (format nil "[unsupported MCP content type: ~a]" type) pending)))))))
      (flush))
    (if projected
        (nreverse projected)
        (list (list :type :text
                    :text (format nil "(~a returned no model-visible content)" tool-name))))))

(defun extract-mcp-text (content tool-name &key image)
  "CONTENT's text, joined by newlines — the native rendering of a result."
  (format nil "~{~a~^~%~}"
          (mapcar (lambda (block) (getf block :text))
                  (project-mcp-content content tool-name :image image))))
