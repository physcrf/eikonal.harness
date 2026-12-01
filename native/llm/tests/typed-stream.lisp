;;;; typed-stream.lisp --- the typed streaming chunk reader

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defparameter +typed-block+
  (list :type :text :text "hello")
  "One assembled block a :BLOCK-END chunk carries.")

(test decodes-the-seven-streaming-members
  (let* ((chunks (list (list :type :block-start :index 0 :block-type :text)
                       (list :type :text-delta :index 0 :text "hel")
                       (list :type :reasoning-delta :index 1 :text "why")
                       (list :type :tool-call-delta :index 2 :id "c1" :name "read"
                             :arguments-delta "{\"p\":")
                       (list :type :block-end :index 0 :block +typed-block+)
                       (list :type :usage :index nil
                             :usage (list :input-tokens 1 :output-tokens 2))
                       (list :type :finish :index nil
                             :reason (list :kind :stop)))))
    (dolist (plist chunks)
      (let ((chunk (decode-stream-chunk plist)))
        (is (typep chunk 'stream-chunk))
        (is (eq (getf plist :type) (stream-chunk-type chunk)))
        (is (equalp plist (encode-stream-chunk chunk)))))))

(test typed-chunk-accessors-read-their-fields
  (let ((start (decode-stream-chunk (list :type :block-start :index 3 :block-type :tool-call)))
        (tool (decode-stream-chunk (list :type :tool-call-delta :index 2 :id "c1"
                                         :name "read" :arguments-delta "{}")))
        (finish (decode-stream-chunk (list :type :finish :index nil
                                          :reason (list :kind :stop)
                                          :replay-state (list :v 1)))))
    (is (eq :tool-call (stream-chunk-block-type start)))
    (is (equal "c1" (stream-chunk-id tool)))
    (is (equal "read" (stream-chunk-name tool)))
    (is (equal "{}" (stream-chunk-arguments-delta tool)))
    (is (equal (list :kind :stop) (stream-chunk-reason finish)))
    (is (equal (list :v 1) (stream-chunk-replay-state finish)))
    (is (null (stream-chunk-text start)))))

(test an-unknown-stream-tag-survives-as-a-raw-chunk
  (let* ((plist (list :type :plugin/delta :index 9 :payload (list :x 1)))
         (chunk (decode-stream-chunk plist)))
    (is (typep chunk 'raw-stream-chunk))
    (is (eq :plugin/delta (stream-chunk-type chunk)))
    (is (equalp plist (encode-stream-chunk chunk)))))
