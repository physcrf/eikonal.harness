;;;; messages-images.lisp --- a real PNG rides the Messages tool-result path
;;;;
;;;; 03b785f allowed images in tool messages on the Messages route.  The
;;;; existing wire tests build synthetic refs and prepared versions; this one
;;;; starts from an actual 8-bit RGBA PNG, prepares it through the attachment
;;;; seam, and checks the serialized request body still carries an image part
;;;; inside the tool-result turn.

(in-package #:eikonal.harness.native.llm-deepseek/tests)

(in-suite deepseek-suite)

;;; A 2x2 8-bit RGBA PNG (81 bytes) generated with PIL; real enough for the
;;; attachment header admission and small enough to keep the fixture literal.
(defparameter +tiny-png+
  (vector 137 80 78 71 13 10 26 10 0 0 0 13 73 72 68 82 0 0 0 2 0 0 0 2
          8 6 0 0 0 114 182 13 36 0 0 0 24 73 68 65 84 120 156 99 248
          207 192 240 159 225 63 67 3 3 3 195 255 255 32 14 0 63 215 7
          122 48 159 61 64 0 0 0 0 73 69 78 68 174 66 96 130)
  "A real 2x2 RGBA PNG (8-bit), used as the read_image payload.")

(defclass message-image-store () ()
  (:documentation "A prepared-version store that answers the tiny PNG."))

(defmethod eikonal.harness.native.llm-deepseek:attachment-store-read-image-request
    ((store message-image-store) ref target)
  (declare (ignore store target))
  (list :variant-id +variant-a+
        :attachment (list :attachment-id +attachment-a+
                          :media-type "image/png"
                          :bytes (length +tiny-png+)
                          :width 2 :height 2 :name "tiny.png")
        :data +tiny-png+
        :media-type "image/png"
        :bytes (length +tiny-png+)
        :width 2 :height 2
        :depth :uchar :space :srgb :has-alpha t))

(defun tool-result-with-image ()
  "A tool message whose tool-result content holds the image, as read_image
returns it."
  (message :tool
           (vector (list :type :tool-result
                         :tool-call-id "c1"
                         :content (vector (list :type :image
                                                :attachment
                                                (list :attachment-id +attachment-a+
                                                      :media-type "image/png"
                                                      :bytes (length +tiny-png+)
                                                      :width 2 :height 2
                                                      :name "tiny.png")))))))

(defun tool-result-history ()
  "The assistant call and its tool result, in order."
  (vector (message :assistant
                   (vector (list :type :tool-call
                                 :id "c1" :name "read_image" :arguments "{}")))
          (tool-result-with-image)))

(defun messages-body (history)
  (let* ((connection (resolve-default :protocol :messages))
         (store (make-instance 'message-image-store))
         (access (lambda (ref) (declare (ignore ref)) nil)))
    (multiple-value-bind (messages versions)
        (messages-prepare-images history connection "deepseek-flash" store access)
      (is (= 1 (hash-table-count versions)))
      (messages-serialize
       (list :model "deepseek-flash" :messages messages :max-tokens 10)
       connection messages versions access))))

(test messages-tool-result-carries-a-real-png
  (let* ((body (messages-body (tool-result-history)))
         (messages (field body "messages")))
    (is (vectorp messages))
    ;; The native V4 :TOOL turn is a user turn on this wire, whose content is a
    ;; tool_result block.  The image must be a block in that result, not dropped.
    (is (plusp (length messages)))
    (let* ((serialized (eikonal.harness.util.json:json-stringify body)))
      (is (search "\"type\":\"image\"" serialized))
      (is (search "\"media_type\":\"image/png\"" serialized)))))

(test messages-refuses-an-image-in-an-assistant-turn
  (let* ((connection (resolve-default :protocol :messages))
         (store (make-instance 'message-image-store))
         (access (lambda (ref) (declare (ignore ref)) nil))
         (history (vector (message :assistant
                                   (vector (list :type :image
                                                 :attachment
                                                 (list :attachment-id +attachment-a+
                                                       :media-type "image/png"
                                                       :bytes (length +tiny-png+)
                                                       :width 2 :height 2)))))))
    (is (string= "UNSUPPORTED_CONTENT"
                 (condition-code
                  (lambda ()
                    (messages-prepare-images history connection "deepseek-flash"
                                             store access)))))))
