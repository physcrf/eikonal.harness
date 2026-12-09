;;;; render.lisp --- keeping binary payloads out of model history
;;;;
;;;; Port of `packages/mcp/mcp-resources/src/render.ts'.  One resource result is
;;;; rendered as attributed text, with every `blob' string replaced by a
;;;; description of its size.  The raw bytes stay in the canonical value, which is
;;;; what a programmatic caller still receives.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `JSON.stringify' with a replacer is a recursive pre-pass plus the writer
;;;;     The original transforms while serializing, keyed on the walk it is
;;;;     already doing.  This port has no replacer hook, so the same transform is
;;;;     a pure walk of the value model — a plist per object, a general vector per
;;;;     array — that answers a new value, and EIKONAL.HARNESS.UTIL.JSON's writer then
;;;;     serializes it with the original's key order and compact spelling.
;;;;
;;;;   The base64 length is a character count
;;;;     `item.length' is UTF-16 code units upstream; the string here holds the
;;;;     same base64 alphabet, so the two agree character for character.

(in-package #:eikonal.harness.native.mcp-resources)

(defun %json-array (value)
  "Whether VALUE is an array of this JSON model: a general vector, not a string."
  (and (arrayp value) (not (stringp value))))

(defun %describe-blobs (value)
  "VALUE with every `blob' string replaced by a binary-payload description.

The walk copies containers and leaves every other leaf borrowed, so the input is
never mutated and the answer is a fresh JSON value."
  (cond ((eq value +empty-object+) value)
        ((%json-array value)
         (let ((copy (make-array (length value))))
           (loop for index from 0 below (length value)
                 do (setf (aref copy index)
                          (%describe-blobs (aref value index))))
           copy))
        ((and (consp value) (json-object-p value))
         (loop for (key item) on value by #'cddr
               append (list key
                            (if (and (equal key "blob") (stringp item))
                                (format nil "[binary resource: ~d base64 characters; available to programmatic callers]"
                                        (length item))
                                (%describe-blobs item)))))
        (t value)))

(defun render-resource-result (server value)
  "Answer the model-facing content for SERVER's canonical resource VALUE.

The result is one text block naming the server and carrying the JSON, with every
binary payload described rather than embedded — so the model never reads base64
while a programmatic caller still holds the bytes in the canonical value."
  (vector (list :type :text
                :text (concatenate 'string
                                   "MCP server: " server
                                   (string #\Newline)
                                   (json-stringify (%describe-blobs value))))))
