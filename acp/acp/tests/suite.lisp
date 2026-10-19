;;;; suite.lisp --- stop reasons and prompt content

(in-package #:eikonal.harness.acp.acp/tests)

(def-suite acp-suite :description "The ACP bridge's pure translation.")

(in-suite acp-suite)

(defun text (value) (list "type" "text" "text" value))
(defun image (&optional (data "AAAA"))
  (list "type" "image" "mimeType" "image/png" "data" data))
(defun link (name uri)
  (list "type" "resource_link" "name" name "uri" uri))
;;; ---------------------------------------------------------------------------
;;; Stop reasons
;;;

(test a-turn-ending-maps-onto-its-stop-reason
  (is (equal "end_turn" (turn-end->stop-reason :completed)))
  (is (equal "max_tokens" (turn-end->stop-reason :max-tokens)))
  ;; An abort by a hook or another owner is ordinary quiescence, not a client cancellation.
  (is (equal "end_turn" (turn-end->stop-reason :aborted)))
  ;; An interruption is the cancellation path.
  (is (equal "cancelled" (turn-end->stop-reason :interrupted)))
  (is (equal "end_turn" (turn-end->stop-reason :blocked)))
  (is (equal "end_turn" (turn-end->stop-reason :error)))
  ;; A seed-only or unknown reason does not invent a cancellation.
  (is (equal "end_turn" (turn-end->stop-reason :forked))))

;;; ---------------------------------------------------------------------------
;;; Prompt content
;;;

(test adjacent-text-and-links-coalesce-into-one-block
  (let ((content (admit-acp-prompt (vector (text "hello ")
                                           (link "a b" "file:///x") (text "world"))
                                   nil)))
    (is (= 1 (length content)))
    (is (eq :text (getf (first content) :type)))
    (let ((text (getf (first content) :text)))
      (is (search "hello " text))
      (is (search "[resource_link name=\"a b\" uri=\"file:///x\"]" text))
      (is (search "world" text)))))

(test an-image-ends-the-text-run-and-keeps-its-position
  (let ((content (admit-acp-prompt (vector (text "before") (image) (text "after")) t)))
    (is (= 3 (length content)))
    (is (eq :text (getf (first content) :type)))
    (is (eq :image (getf (second content) :type)))
    (is (= 0 (getf (second content) :index)))
    (is (equal "after" (getf (third content) :text))))
  ;; A second image continues the numbering.
  (let ((content (admit-acp-prompt (vector (image) (image)) t)))
    (is (equal '(0 1) (mapcar (lambda (block) (getf block :index)) content)))))

(test unsupported-prompt-content-is-refused-by-kind
  (is (equal "inline image prompts were not advertised by this connection"
             (refusal-of (lambda () (admit-acp-prompt (vector (image)) nil)))))
  (is (equal "audio prompt content is not supported"
             (refusal-of (lambda ()
                           (admit-acp-prompt (vector (list "type" "audio")) nil)))))
  (is (equal "embedded resource prompt content is not supported"
             (refusal-of (lambda ()
                           (admit-acp-prompt (vector (list "type" "resource")) nil)))))
  (is (equal "unsupported ACP prompt content"
             (refusal-of (lambda ()
                           (admit-acp-prompt (vector (list "type" "video")) nil))))))

(test validation-happens-before-any-block-is-assembled
  ;; A valid text followed by an unsupported block fails the whole prompt: the client's message is
  ;; never half-admitted.
  (is (equal "audio prompt content is not supported"
             (refusal-of (lambda ()
                           (admit-acp-prompt (vector (text "ok") (list "type" "audio")) nil)))))
  (is (equal "ACP prompt content block was not an object"
             (refusal-of (lambda () (admit-acp-prompt (vector "text") nil))))))

(test an-empty-or-whitespace-prompt-is-refused
  (is (equal "empty prompt" (refusal-of (lambda () (admit-acp-prompt (vector) nil)))))
  (is (equal "empty prompt"
             (refusal-of (lambda () (admit-acp-prompt (vector (text "  ")) nil)))))
  ;; An image alone is not empty.
  (is (= 1 (length (admit-acp-prompt (vector (image)) t)))))

(test a-resource-link-quotes-its-name-and-uri
  (is (equal (format nil "~%[resource_link name=\"a\\\"b\" uri=\"u\"]~%")
             (resource-link-text "a\"b" "u"))))

(eikonal.harness.util.test-support:define-test-runner run-tests acp-suite "Harness ACP content Common Lisp port")
