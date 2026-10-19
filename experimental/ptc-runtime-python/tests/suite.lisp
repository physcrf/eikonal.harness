;;;; suite.lisp --- the child's frames

(in-package #:eikonal.harness.experimental.ptc-runtime-python/tests)

(def-suite ptc-python-suite :description "The Python PTC runtime's child-frame validation.")

(in-suite ptc-python-suite)

(defun frame (&rest members) members)

;;; ---------------------------------------------------------------------------
;;; Simple frames
;;;

(test a-boot-ack-and-a-log-frame-are-rebuilt
  (is (equal '(:type :boot-ack) (validate-child-frame (frame "type" "boot-ack"))))
  (is (equal '(:type :log :text "hi")
             (validate-child-frame (frame "type" "log" "text" "hi"))))
  ;; Only the literal true marks truncation or an open line.
  (is (equal '(:type :log :text "hi" :truncated t :open t)
             (validate-child-frame (frame "type" "log" "text" "hi"
                                          "truncated" t "open" t))))
  (is (equal '(:type :log :text "hi")
             (validate-child-frame (frame "type" "log" "text" "hi" "truncated" "yes")))))

(test a-log-without-text-is-dropped
  (is (null (validate-child-frame (frame "type" "log"))))
  (is (null (validate-child-frame (frame "type" "log" "text" 42)))))

;;; ---------------------------------------------------------------------------
;;; Calls
;;;

(test a-call-carries-its-id-target-and-args
  (is (equal '(:type :call :id 7 :global "tools" :name "read" :args ("path" "a"))
             (validate-child-frame (frame "type" "call" "id" 7 "global" "tools"
                                          "name" "read" "args" '("path" "a"))))))

(test a-call-without-args-is-dropped
  ;; A forged frame can omit `args'; invoking the binding with a non-JSON value would bypass the
  ;; argument boundary.
  (is (null (validate-child-frame (frame "type" "call" "id" 1 "global" "g" "name" "n")))))

(test a-call-id-must-be-a-finite-non-negative-zero-number
  (flet ((id-frame (id)
           (validate-child-frame (frame "type" "call" "id" id "global" "g" "name" "n"
                                        "args" '()))))
    (is (null (id-frame "1")))
    (is (null (id-frame nil)))
    ;; Negative zero would re-serialize as 0 and collide with a real id 0.
    (is (null (id-frame (- 0.0d0))))
    (is (not (null (id-frame 0))))
    ;; A non-finite id cannot be echoed back as JSON.
    (is (null (id-frame (sb-kernel:make-double-float #x7ff00000 0))))))

(test a-call-argument-must-be-lossless-json
  (is (null (validate-child-frame (frame "type" "call" "id" 1 "global" "g" "name" "n"
                                         "args" (sb-kernel:make-double-float #x7ff00000 0)))))
  (is (null (validate-child-frame (frame "type" "call" "id" 1 "global" "g" "name" "n"
                                         "args" (list "x" (- 0.0d0))))))
  (is (not (null (validate-child-frame (frame "type" "call" "id" 1 "global" "g" "name" "n"
                                             "args" '("x" 1.5)))))))

;;; ---------------------------------------------------------------------------
;;; Done
;;;

(test a-clean-done-carries-an-optional-value
  (is (equal '(:type :done) (validate-child-frame (frame "type" "done"))))
  (is (equal '(:type :done :value 42)
             (validate-child-frame (frame "type" "done" "value" 42)))))

(test a-done-error-carries-a-known-kind-and-a-message
  (dolist (kind '("exception" "invalid-output" "output-limit" "timeout"))
    (is (equal (list :type :done :error (list :kind kind :message "boom"))
               (validate-child-frame (frame "type" "done"
                                            "error" (list "kind" kind "message" "boom"))))))
  ;; An unknown kind, a missing message, and a non-object error are all dropped.
  (is (null (validate-child-frame (frame "type" "done"
                                         "error" (list "kind" "mystery" "message" "x")))))
  (is (null (validate-child-frame (frame "type" "done" "error" (list "kind" "exception")))))
  (is (null (validate-child-frame (frame "type" "done" "error" "boom")))))

(test a-forged-done-may-carry-both-value-and-error
  ;; Both are preserved; a consumer checks `error' first, and dropping either would guess.
  (let ((validated (validate-child-frame (frame "type" "done" "value" 1
                                                "error" (list "kind" "exception"
                                                              "message" "boom")))))
    (is (= 1 (getf validated :value)))
    (is (equal "exception" (getf (getf validated :error) :kind)))))

(test unknown-or-malformed-frames-are-dropped
  (is (null (validate-child-frame (frame "type" "boot"))))
  (is (null (validate-child-frame (frame "type" "reply" "id" 1))))
  (is (null (validate-child-frame "not an object")))
  (is (null (validate-child-frame nil)))
  (is (null (validate-child-frame (frame "no-type" 1)))))

(eikonal.harness.util.test-support:define-test-runner run-tests ptc-python-suite "Harness Python PTC protocol Common Lisp port")
