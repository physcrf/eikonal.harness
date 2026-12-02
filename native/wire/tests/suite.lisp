;;;; suite.lisp --- the wire exit protocol's checks
;;;;
;;;; Two kinds of case: the protocol itself (registration, refusal, encode-only),
;;;; and the exits this checkout actually ships, replayed against the frozen bytes
;;;; under fixtures/wire/.  The second kind is the point: a native exit that cannot
;;;; reproduce a fixture byte for byte is a wire change wearing a refactor's name.

(in-package #:eikonal.harness.native.wire/tests)

(def-suite wire-suite
  :description "Wire exits as objects, and the frozen bytes they must reproduce.")

(in-suite wire-suite)

(defun fixture-directory ()
  "fixtures/wire at the checkout root, resolved from the system's own directory.

*LOAD-TRUENAME* is the fasl at run time, so the root cannot be counted from the
source file's depth."
  (merge-pathnames "../../fixtures/wire/"
                   (asdf:system-source-directory "eikonal.harness.native.wire")))

(defun fixture-text (name)
  (string-trim '(#\Space #\Tab #\Newline)
               (uiop:read-file-string
                (merge-pathnames (concatenate 'string name ".json")
                                 (fixture-directory)))))

(defun %keyword-keys (plist)
  "PLIST in the session layer's wire model: keyword keys, keyword `:type'."
  (loop for (key value) on plist by #'cddr
        for k = (if (stringp key) (intern (string-upcase key) :keyword) key)
        append (list k (if (and (eq k :type) (stringp value))
                           (intern (string-upcase value) :keyword)
                           value))))

;;; ---------------------------------------------------------------------------
;;; The protocol
;;; ---------------------------------------------------------------------------

(test a-registered-exit-encodes-and-decodes
  (register-wire-exit (make-wire-exit
                       :name :cons-codec
                       :encode (lambda (value) (list :value value))
                       :decode (lambda (plist) (getf plist :value))))
  (is (equal '(:value 42) (encode-wire :cons-codec 42)))
  (is (= 42 (decode-wire :cons-codec (list :value 42))))
  (is (member :cons-codec (wire-exit-names))))

(test an-unknown-exit-is-refused
  (signals unknown-wire-exit (find-wire-exit :nope))
  (is (null (find-wire-exit :nope :errorp nil))))

(test a-duplicate-needs-explicit-replacement
  (let ((first (make-wire-exit :name :dupe
                               :encode (lambda (value) (list :first value))))
        (second (make-wire-exit :name :dupe
                                :encode (lambda (value) (list :second value)))))
    (register-wire-exit first)
    (signals duplicate-wire-exit (register-wire-exit second))
    (register-wire-exit second :replace t)
    (is (equal '(:second 1) (encode-wire :dupe 1)))))

(test an-encode-only-exit-refuses-decoding
  (register-wire-exit (make-wire-exit :name :encode-only
                                      :encode (lambda (value) (list :value value))))
  (signals decode-not-supported (decode-wire :encode-only (list :value 1))))

(test an-invalid-declaration-is-refused
  (signals invalid-wire-exit (make-wire-exit :name "not-a-keyword"
                                             :encode #'identity))
  (signals invalid-wire-exit (make-wire-exit :name :bad
                                             :encode "not-a-function")))

(test encode-must-answer-a-plist
  (register-wire-exit (make-wire-exit :name :bad-answer
                                      :encode (lambda (value) value)))
  (signals invalid-wire-exit (encode-wire :bad-answer 42)))

;;; ---------------------------------------------------------------------------
;;; The exits this checkout ships, replayed against fixtures/wire
;;; ---------------------------------------------------------------------------

(defun register-shipped-exits ()
  (register-wire-exit
   (make-wire-exit
    :name :event
    :encode #'eikonal.harness.native.session:encode-event
    :decode #'eikonal.harness.native.session:decode-event
    :documentation "Session event envelope; keyword wire model.")
   :replace t)
  (register-wire-exit
   (make-wire-exit
    :name :tool-result
    :encode #'eikonal.harness.native.tools:tool-result-to-plist
    :decode #'eikonal.harness.native.tools:tool-result-from-plist
    :documentation "Tool result; string-key wire model.")
   :replace t))

(test the-event-exit-reproduces-the-frozen-bytes
  (register-shipped-exits)
  (let* ((text (fixture-text "event-turn-start"))
         (plist (%keyword-keys (json-parse text)))
         (event (decode-wire :event plist)))
    (is (typep event 'eikonal.harness.native.session:turn-start-event))
    (is (string= text (json-stringify (encode-wire :event event))))))

(test the-tool-result-exit-reproduces-the-frozen-bytes
  (register-shipped-exits)
  (dolist (name '("tool-result-success" "tool-result-error"))
    (let* ((text (fixture-text name))
           (plist (json-parse text))
           (result (decode-wire :tool-result plist)))
      (is (string= text (json-stringify (encode-wire :tool-result result)))))))

(test the-shipped-exits-are-declared-with-documentation
  (register-shipped-exits)
  (dolist (name '(:event :tool-result))
    (is (stringp (wire-exit-documentation (find-wire-exit name))))))

(eikonal.harness.util.test-support:define-test-runner
    run-tests wire-suite "Wire exit protocol")
