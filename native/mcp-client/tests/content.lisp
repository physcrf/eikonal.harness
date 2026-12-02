;;;; content.lisp --- MCP result blocks projected

(in-package #:eikonal.harness.native.mcp-client/tests)

(in-suite mcp-client-suite)

(defun mcp-block (type &rest fields)
  (append (list "type" type) fields))

(defun content-of (&rest blocks)
  (coerce blocks 'vector))

;;; ---------------------------------------------------------------------------
;;; Text runs and their coalescing
;;; ---------------------------------------------------------------------------

(test adjacent-text-blocks-coalesce-into-one
  (let ((projected (project-mcp-content
                    (content-of (mcp-block "text" "text" "one")
                                (mcp-block "text" "text" "two"))
                    "srv")))
    (is (= 1 (length projected)))
    (is (equal "one
two" (getf (first projected) :text)))))

(test an-image-splits-the-text-run-around-it
  (let ((projected (project-mcp-content
                    (content-of (mcp-block "text" "text" "before")
                                (mcp-block "image" "mimeType" "image/png"
                                       "data" "aGk=")
                                (mcp-block "text" "text" "after"))
                    "srv")))
    ;; before | diagnostic | after
    (is (= 3 (length projected)))
    (is (equal "before" (getf (first projected) :text)))
    (is (search "image unavailable: image/png" (getf (second projected) :text)))
    (is (equal "after" (getf (third projected) :text)))))

(test an-admitted-image-uses-the-caller-projector
  (let ((projected (project-mcp-content
                    (content-of (mcp-block "image" "mimeType" "image/png"))
                    "srv"
                    :image (lambda (value index)
                             (declare (ignore value))
                             (list :type :image :index index)))))
    (is (eq :image (getf (first projected) :type)))
    (is (= 0 (getf (first projected) :index)))))

;;; ---------------------------------------------------------------------------
;;; Diagnostics
;;; ---------------------------------------------------------------------------

(test every-unshowable-block-says-why
  (let ((projected (project-mcp-content
                    (content-of (mcp-block "resource_link" "name" "doc" "uri" "file:///doc")
                                (mcp-block "resource_link" "uri" "file:///nameless")
                                (mcp-block "audio" "mimeType" "audio/wav")
                                (mcp-block "resource" "uri" "file:///r")
                                (mcp-block "mystery")
                                "not-an-object")
                    "srv")))
    ;; All of it is one coalesced text block, in the server's order.
    (let ((text (getf (first projected) :text)))
      (is (search "Resource link: doc (file:///doc)" text))
      (is (search "missing its name or URI" text))
      (is (search "audio result unsupported: audio/wav" text))
      (is (search "embedded resource unsupported" text))
      (is (search "unsupported MCP content type: mystery" text))
      (is (search "expected an object" text)))))

(test an-empty-result-still-tells-the-model-something
  (let ((projected (project-mcp-content (content-of) "srv")))
    (is (= 1 (length projected)))
    (is (equal "(srv returned no model-visible content)" (getf (first projected) :text))))
  ;; A text block without text contributes nothing.
  (let ((projected (project-mcp-content (content-of (mcp-block "text")) "srv")))
    (is (equal "(srv returned no model-visible content)" (getf (first projected) :text)))))

(test the-extracted-text-is-the-joined-blocks
  (is (equal "one
two"
             (extract-mcp-text (content-of (mcp-block "text" "text" "one")
                                           (mcp-block "text" "text" "two"))
                               "srv")))
  ;; An image's diagnostic takes its place in the text.
  (is (search "image unavailable"
              (extract-mcp-text (content-of (mcp-block "image" "mimeType" "image/webp")) "srv"))))

(test an-unknown-media-type-is-named-in-the-diagnostic
  (is (equal "[image unavailable: unknown media type; because; raw image data remains available to programmatic callers]"
             (image-diagnostic (mcp-block "image") "because"))))
