;;;; protocol.lisp --- the handshake and the paged listing

(in-package #:eikonal.harness.native.mcp-client/tests)

(in-suite mcp-client-suite)

(defun refusal-of-2 (thunk)
  (let ((caught nil))
    (handler-case (funcall thunk)
      (error (condition) (setf caught (princ-to-string condition))))
    caught))

;;; ---------------------------------------------------------------------------
;;; The handshake
;;;

(test the-initialize-request-states-a-supported-version
  (let ((params (initialize-request "1.2.3")))
    (is (member (getf params :protocol-version) +mcp-protocol-versions+ :test #'equal))
    (is (equal "dsh" (getf (getf params :client-info) :name)))
    (is (equal "1.2.3" (getf (getf params :client-info) :version)))
    ;; No client capabilities are claimed.
    (is (equal '(:empty-object) (getf params :capabilities))))
  ;; A caller may offer an older version explicitly, but not an unknown one.
  (is (equal "2024-11-05"
             (getf (initialize-request "1" :protocol-version "2024-11-05") :protocol-version)))
  (is (refusal-of-2 (lambda () (initialize-request "1" :protocol-version "1999-01-01")))))

(test only-known-answered-versions-are-accepted
  (is (supported-protocol-version-p "2025-06-18"))
  (is (not (supported-protocol-version-p "2019-01-01")))
  (is (not (supported-protocol-version-p nil)))
  (is (not (supported-protocol-version-p 42))))

(test a-server-without-the-tools-capability-is-not-asked
  (is (server-advertises-tools-p '("tools")))
  (is (server-advertises-tools-p '("prompts" "tools")))
  ;; No capability, an empty set, or a malformed one answers no.
  (is (not (server-advertises-tools-p '())))
  (is (not (server-advertises-tools-p nil)))
  (is (not (server-advertises-tools-p '("prompts")))))

;;; ---------------------------------------------------------------------------
;;; The paged listing
;;;

(test pages-accumulate-in-order
  (let ((tools (accumulate-tools-pages
                (list (list :tools '("a" "b") :next-cursor "c1")
                      (list :tools '("c") :next-cursor "c2")
                      (list :tools '("d"))))))
    (is (equal '("a" "b" "c" "d") tools))))

(test a-repeated-cursor-is-refused
  (let ((message (refusal-of-2 (lambda ()
                                 (accumulate-tools-pages
                                  (list (list :tools '("a") :next-cursor "c1")
                                        (list :tools '("b") :next-cursor "c1")))))))
    (is (search "repeated pagination cursor" message))
    (is (search "c1" message))))

(test a-cycle-of-cursors-is-refused
  (is (search "repeated pagination cursor"
              (refusal-of-2 (lambda ()
                              (accumulate-tools-pages
                               (list (list :tools '("a") :next-cursor "c1")
                                     (list :tools '("b") :next-cursor "c2")
                                     (list :tools '("c") :next-cursor "c1"))))))))

(test too-many-pages-are-refused
  (let ((pages (loop for index from 1 to 5
                     collect (list :tools (list (format nil "t~a" index))
                                   :next-cursor (format nil "c~a" index)))))
    (is (search "more than 2 tool pages"
                (refusal-of-2 (lambda () (accumulate-tools-pages pages :max-pages 2)))))))

(test a-single-page-without-a-cursor-is-a-complete-listing
  (is (equal '("only") (accumulate-tools-pages (list (list :tools '("only")))))))
