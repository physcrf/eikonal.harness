;;;; results.lisp --- navigation and hover results normalized
;;;;
;;;; Port of the result half of `packages/lsp/lsp-stdio/src/translate.ts': a navigation payload
;;;; may be a `Location', an array of `Location's, an array of `LocationLink's, or null, and a
;;;; hover payload may be a string, an array of marked strings, or markup content.  Every shape
;;;; this host does not understand is a `LSP_MALFORMED_RESPONSE', not an empty answer: an
;;;; unreadable `go to definition' that answered "nothing" would be indistinguishable from a
;;;; symbol with no definition.
;;;;
;;;; Differences from the original:
;;;;   Payloads are string-keyed plists
;;;;     They are the server's JSON, so `JSON-OBJECT-FIELD' reads them and every structural guard
;;;;     checks the member it needs.
;;;;   A coordinate is a non-negative integer
;;;;     `LINE' and `CHARACTER' are protocol coordinates; a fractional or negative one is not a
;;;;     position and is refused with the rest of the malformed payload.

(in-package #:eikonal.harness.lsp.lsp-stdio)

(define-condition lsp-malformed-response (error)
  ((message-text :initarg :message-text :reader lsp-malformed-response-message))
  (:report (lambda (condition stream)
             (write-string (lsp-malformed-response-message condition) stream))))

(defun %malformed (format-control &rest arguments)
  (error 'lsp-malformed-response
         :message-text (apply #'format nil format-control arguments)))

(defun %coordinate-p (value)
  (and (integerp value) (not (minusp value))))

(defun %position-p (value)
  (and (eikonal.harness.util.json:json-object-p value)
       (%coordinate-p (eikonal.harness.util.json:json-object-field value "line"))
       (%coordinate-p (eikonal.harness.util.json:json-object-field value "character"))))

(defun %range-p (value)
  (and (eikonal.harness.util.json:json-object-p value)
       (%position-p (eikonal.harness.util.json:json-object-field value "start"))
       (%position-p (eikonal.harness.util.json:json-object-field value "end"))))

(defun %range->plist (range)
  "RANGE as the seam's `(:start (:line N :character N) :end …)'."
  (flet ((wire-position (value)
           (list :line (eikonal.harness.util.json:json-object-field value "line")
                 :character (eikonal.harness.util.json:json-object-field value "character"))))
    (list :start (wire-position (eikonal.harness.util.json:json-object-field range "start"))
          :end (wire-position (eikonal.harness.util.json:json-object-field range "end")))))

(defun %location-link-p (value)
  (and (eikonal.harness.util.json:json-object-p value)
       (stringp (eikonal.harness.util.json:json-object-field value "targetUri"))
       (%range-p (eikonal.harness.util.json:json-object-field value "targetSelectionRange"))))

(defun %location-p (value)
  (and (eikonal.harness.util.json:json-object-p value)
       (stringp (eikonal.harness.util.json:json-object-field value "uri"))
       (%range-p (eikonal.harness.util.json:json-object-field value "range"))))

(defun normalize-locations (payload)
  "PAYLOAD normalized into `(:uri … :range …)' locations, or the empty list for null.

A null answers no locations; a missing payload is malformed, because the server owed an answer.
An element that is neither shape is malformed: guessing would report the wrong file."
  (cond
    ((null payload) '())
    ((eq payload :undefined) (%malformed "LSP navigation result was missing"))
    (t
     (let ((elements (if (and (vectorp payload) (not (stringp payload)))
                         (coerce payload 'list)
                         (list payload))))
       (loop for element in elements
             collect (cond
                       ((not (eikonal.harness.util.json:json-object-p element))
                        (%malformed "LSP navigation result contained a non-object entry"))
                       ((%location-link-p element)
                        (list :uri (eikonal.harness.util.json:json-object-field element "targetUri")
                              :range (%range->plist
                                      (eikonal.harness.util.json:json-object-field element
                                                                       "targetSelectionRange"))))
                       ((%location-p element)
                        (list :uri (eikonal.harness.util.json:json-object-field element "uri")
                              :range (%range->plist
                                      (eikonal.harness.util.json:json-object-field element "range"))))
                       (t (%malformed "LSP navigation result contained neither a Location nor a LocationLink"))))))))

(defun %marked-string-p (value)
  (or (stringp value)
      (and (eikonal.harness.util.json:json-object-p value)
           (stringp (eikonal.harness.util.json:json-object-field value "language"))
           (stringp (eikonal.harness.util.json:json-object-field value "value")))))

(defun %render-marked-string (value)
  "A marked string rendered: the string verbatim, or a language-tagged fenced block."
  (if (stringp value)
      value
      (format nil "```~a~%~a~%```"
              (eikonal.harness.util.json:json-object-field value "language")
              (eikonal.harness.util.json:json-object-field value "value"))))

(defun %render-hover-contents (contents)
  "The three `Hover.contents' encodings rendered into one string."
  (cond
    ((null contents) (%malformed "LSP hover result had no contents"))
    ((eq contents :undefined) (%malformed "LSP hover result had no contents"))
    ((stringp contents) contents)
    ((and (vectorp contents) (not (stringp contents)))
     (format nil "~{~a~^~%~%~}"
             (loop for value across contents
                   collect (if (%marked-string-p value)
                               (%render-marked-string value)
                               (%malformed "LSP hover contents contained a malformed MarkedString")))))
    ((eikonal.harness.util.json:json-object-p contents)
     (let ((kind (eikonal.harness.util.json:json-object-field contents "kind"))
           (value (eikonal.harness.util.json:json-object-field contents "value")))
       (cond
         ((member kind '("markdown" "plaintext") :test #'equal)
          (if (stringp value)
              value
              (%malformed "LSP hover MarkupContent value was not a string")))
         ((and (stringp (eikonal.harness.util.json:json-object-field contents "language"))
               (stringp value))
          (%render-marked-string contents))
         (t (%malformed "LSP hover contents were not MarkupContent, MarkedString, or an array")))))
    (t (%malformed "LSP hover contents were not MarkupContent, MarkedString, or an array"))))

(defun normalize-hover (payload)
  "PAYLOAD normalized into `(:contents … [:range …])', or NIL when there is no content.

An empty rendering answers NIL rather than a hover with an empty string: a hover that shows
nothing is the same as no hover."
  (cond
    ((null payload) nil)
    ((eq payload :undefined) (%malformed "LSP hover result was missing"))
    ((not (eikonal.harness.util.json:json-object-p payload)) (%malformed "LSP hover result was not an object"))
    (t
     (let ((contents (%render-hover-contents (eikonal.harness.util.json:json-object-field payload "contents"))))
       (when (zerop (length contents))
         (return-from normalize-hover nil))
       (let ((range (eikonal.harness.util.json:json-object-field payload "range")))
         (cond
           ((null range) (list :contents contents))
           ((%range-p range) (list :contents contents :range (%range->plist range)))
           (t (%malformed "LSP hover result contained a malformed range"))))))))
