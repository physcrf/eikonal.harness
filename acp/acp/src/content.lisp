;;;; content.lisp --- the automation wire's prompt content
;;;;
;;;; Port of `packages/acp/acp/src/codec.ts' and the pure half of `content.ts': the harness's turn
;;;; ending mapped onto ACP's stop reasons, and an untrusted client prompt turned into ordered core
;;;; content.  Every wire block is validated **before** anything is persisted, because a late
;;;; rejection after a write would leave the client's message half-admitted.
;;;;
;;;; Differences from the original:
;;;;   Images are placeholders here
;;;;     The original decodes and saves the image batch, then re-inserts the durable references.
;;;;     This port validates the block and keeps its wire position as `(:type :image :index N)';
;;;;     saving belongs to the attachment store, which is composition.
;;;;   Blocks are string-keyed plists
;;;;     They are JSON, so `JSON-OBJECT-FIELD' reads them.

(in-package #:eikonal.harness.acp.acp)

(define-condition acp-content-error (error)
  ((message-text :initarg :message-text :reader acp-content-error-message)
   (kind :initarg :kind :initform :invalid :reader acp-content-error-kind))
  (:report (lambda (condition stream)
             (write-string (acp-content-error-message condition) stream))))

(defun %fail (format-control &rest arguments)
  (error 'acp-content-error :message-text (apply #'format nil format-control arguments)))

(defparameter +stop-reasons+
  '("end_turn" "max_tokens" "cancelled")
  "The ACP stop reasons this bridge can report.")

(defun turn-end->stop-reason (kind)
  "The ACP stop reason for the harness turn ending KIND.

`cancelled' is reserved for an explicit client cancellation and for disposal, both settled out of
band.  A turn aborted by a hook or another owner is ordinary quiescence and reports `end_turn', which
is why KIND is not simply translated by name."
  (case kind
    (:completed "end_turn")
    (:max-tokens "max_tokens")
    (:aborted "end_turn")
    (:interrupted "cancelled")
    (:blocked "end_turn")
    (:error "end_turn")
    ;; Every live-turn member is listed above; a seed-only variant such as `forked' never ends an
    ;; ACP prompt turn, and an unknown one degrades to ordinary quiescence rather than inventing a
    ;; cancellation.
    (t "end_turn")))

(defun resource-link-text (name uri)
  "The text a resource link contributes: a bracketed line naming it.

The name and URI are JSON-quoted so a newline or bracket in either cannot forge a second line."
  (format nil "~%[resource_link name=~a uri=~a]~%"
          (eikonal.harness.util.json:json-stringify name)
          (eikonal.harness.util.json:json-stringify uri)))

(defun %block-type (block)
  (eikonal.harness.util.json:json-object-field block "type"))

(defun admit-acp-prompt (prompt image-enabled)
  "PROMPT validated and assembled into ordered core content.

Text and resource links **coalesce** into one text block each run; an image ends the run, so the
client's order survives.  A prompt with no image and no non-whitespace text is `empty prompt' — a
turn with nothing to say must fail here rather than reach the model as a blank message."
  (unless (and (vectorp prompt) (not (stringp prompt)))
    (%fail "ACP prompt must be an array of content blocks"))
  (let ((blocks (coerce prompt 'list)))
    ;; First pass: validate every block before anything is assembled.
    (dolist (block blocks)
      (unless (and (consp block) (stringp (first block)))
        (%fail "ACP prompt content block was not an object"))
      (let ((type (%block-type block)))
        (cond
          ((member type '("text" "resource_link") :test #'equal) nil)
          ((equal type "image")
           (unless image-enabled
             (%fail "inline image prompts were not advertised by this connection"))
           (let ((media-type (eikonal.harness.util.json:json-object-field block "mimeType"))
                 (data (eikonal.harness.util.json:json-object-field block "data")))
             (unless (and (stringp media-type) (stringp data))
               (%fail "inline image prompts require an mimeType and data"))))
          ((equal type "audio") (%fail "audio prompt content is not supported"))
          ((equal type "resource") (%fail "embedded resource prompt content is not supported"))
          (t (%fail "unsupported ACP prompt content")))))
    ;; Second pass: assemble, coalescing adjacent text.
    (let ((content '())
          (pending (make-string-output-stream))
          (pending-p nil)
          (image-index 0))
      (flet ((flush ()
               (when pending-p
                 (push (list :type :text :text (get-output-stream-string pending)) content)
                 (setf pending (make-string-output-stream)
                       pending-p nil))))
        (dolist (block blocks)
          (let ((type (%block-type block)))
            (cond
              ((equal type "text")
               (write-string (or (eikonal.harness.util.json:json-object-field block "text") "") pending)
               (setf pending-p t))
              ((equal type "resource_link")
               (write-string (resource-link-text
                              (eikonal.harness.util.json:json-object-field block "name")
                              (eikonal.harness.util.json:json-object-field block "uri"))
                             pending)
               (setf pending-p t))
              ((equal type "image")
               (flush)
               (push (list :type :image :index image-index) content)
               (incf image-index)))))
        (flush))
      (setf content (nreverse content))
      (unless (some (lambda (block)
                      (or (eq (getf block :type) :image)
                          (and (eq (getf block :type) :text)
                               (plusp (length (string-trim '(#\Space #\Tab #\Newline #\Return)
                                                           (getf block :text)))))))
                    content)
        (%fail "empty prompt"))
      content)))
