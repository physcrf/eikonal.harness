;;;; wire-fixtures.lisp --- freeze and replay the four wire exits
;;;;
;;;;   WIRE_FIXTURES=record sbcl --non-interactive --load tools/wire-fixtures.lisp
;;;;   HOME=$PWD/.scratch-home sbcl --non-interactive --load tools/wire-fixtures.lisp
;;;;
;;;; Phase 0 of docs/native-roadmap.md: before any representation changes, pin
;;;; the bytes each exit produces.  A fixture is one JSON text under
;;;; `fixtures/wire/'; the check mode proves two things per fixture:
;;;;
;;;;   1. a freshly constructed value still encodes to that exact text
;;;;      (the encoder did not change its shape or key order);
;;;;   2. the text parses, decodes to the expected object, and re-encodes to the
;;;;      same text (the reader and the encoder agree).
;;;;
;;;; RECORD is deliberate, not a convenience: a fixture records today's answer.
;;;; Review the diff before committing a re-recorded fixture; a changed byte is
;;;; a wire change and needs a session-format migration codec, not a re-record.

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))
(asdf:load-system "eikonal.harness")

(defparameter *fixture-dir*
  (merge-pathnames "fixtures/wire/" *checkout*))

(defparameter *record-p*
  (string-equal (or (uiop:getenv "WIRE_FIXTURES") "check") "record"))

(defun %fixed-time () 1764600000000)

(defun %text-block (text)
  (vector (list :type :text :text text)))

(defun %event-samples ()
  "Fresh values, each encoded through the session catalog the log uses."
  (list
   (list :name "event-user-message" :kind :event
         :class 'eikonal.harness.native.session:user-message-event
         :make (lambda ()
                 (make-instance 'eikonal.harness.native.session:user-message-event
                                :type :user/message
                                :seq 1
                                :time (%fixed-time)
                                :data nil
                                ;; A fixed ID keeps the fixture byte-stable;
                                ;; MAKE-USER-MESSAGE mints a fresh one.
                                :message (eikonal.harness.native.llm:decode-message
                                          (list :id "fixture-message-1"
                                                :role "user"
                                                :content (%text-block "list the files")
                                                :source (list :kind :user))))))
   (list :name "event-tool-call" :kind :event
         :class 'eikonal.harness.native.session:tool-call-event
         :make (lambda ()
                 (make-instance 'eikonal.harness.native.session:tool-call-event
                                :type :tool/call
                                :seq 2
                                :time (%fixed-time)
                                :data nil
                                :turn 1
                                :step 1
                                :call-id "call-01"
                                :name "fs_read"
                                :arguments "{\"path\":\"README.md\"}")))
   (list :name "event-turn-start" :kind :event
         :class 'eikonal.harness.native.session:turn-start-event
         :make (lambda ()
                 (make-instance 'eikonal.harness.native.session:turn-start-event
                                :type :turn/start
                                :seq 3
                                :time (%fixed-time)
                                :data nil
                                :turn 1)))
   (list :name "event-turn-end" :kind :event
         :class 'eikonal.harness.native.session:turn-end-event
         :make (lambda ()
                 (make-instance 'eikonal.harness.native.session:turn-end-event
                                :type :turn/end
                                :seq 4
                                :time (%fixed-time)
                                :data nil
                                :turn 1
                                :reason :completed)))
   (list :name "event-todo-write" :kind :event
         :class 'eikonal.harness.native.session:todo-write-event
         :make (lambda ()
                 (make-instance 'eikonal.harness.native.session:todo-write-event
                                :type :todo/write
                                :seq 6
                                :time (%fixed-time)
                                :data nil
                                :todos-present-p t
                                :todos (vector (list "content" "write the docs"
                                                     "status" "completed")
                                               (list "content" "ship it"
                                                     "status" "pending")))))
   ;; A type this build does not know: the reader must hand back the raw plist
   ;; byte-for-byte, which is the forward-compatibility contract.
   (list :name "event-unknown-type" :kind :event
         :class 'eikonal.harness.native.session:raw-session-event
         :make (lambda ()
                 (let ((plist (list :type :future/thing
                                    :seq 5
                                    :time (%fixed-time)
                                    :data (list :kind "x" :count 2))))
                   (make-instance 'eikonal.harness.native.session:raw-session-event
                                  :type :future/thing
                                  :seq 5
                                  :time (%fixed-time)
                                  :data (getf plist :data)
                                  :raw plist))))))

(defun %tool-result-samples ()
  (list
   (list :name "tool-result-success" :kind :tool-result
         :make (lambda ()
                 (eikonal.harness.native.tools:tool-result-to-plist
                  (eikonal.harness.native.tools:make-tool-result
                   :content (%text-block "ok")
                   :is-error nil
                   :value "ok"
                   :value-present-p t))))
   (list :name "tool-result-error" :kind :tool-result
         :make (lambda ()
                 (eikonal.harness.native.tools:tool-result-to-plist
                  (eikonal.harness.native.tools:make-tool-result
                   :content #()
                   :is-error t
                   :error (list :code "ENOENT" :message "missing file")
                   :error-present-p t))))))

(defun %samples ()
  (append (%event-samples) (%tool-result-samples)))

(defun %fixture-path (name)
  (merge-pathnames (concatenate 'string name ".json") *fixture-dir*))

(defun %encoded-text (sample)
  (let ((value (funcall (getf sample :make))))
    (ecase (getf sample :kind)
      (:event
       (eikonal.harness.native.session-persistence-jsonl:event-line
        (eikonal.harness.native.session:encode-event value)))
      (:tool-result
       (eikonal.harness.util.json:json-stringify value)))))

(defun %keyword-keys (plist)
  "PLIST in the session layer's wire model: keyword keys, keyword `:type'.

JSON parsing answers string keys and a string type; the session readers take the
in-memory wire model, whose type is a keyword.  Order is preserved, which is what
makes the re-encoded text comparable byte for byte."
  (loop for (key value) on plist by #'cddr
        for k = (if (stringp key) (intern (string-upcase key) :keyword) key)
        append (list k (if (and (eq k :type) (stringp value))
                           (intern (string-upcase value) :keyword)
                           value))))

(defun %round-trip-text (text kind)
  (let* ((plist (eikonal.harness.util.json:json-parse text)))
    (ecase kind
      (:event
       (eikonal.harness.native.session-persistence-jsonl:event-line
        (eikonal.harness.native.session:encode-event
         (eikonal.harness.native.session:decode-event (%keyword-keys plist)))))
      (:tool-result
       (eikonal.harness.util.json:json-stringify
        (eikonal.harness.native.tools:tool-result-to-plist
         (eikonal.harness.native.tools:tool-result-from-plist plist)))))))

(defun %record ()
  (ensure-directories-exist *fixture-dir*)
  (dolist (sample (%samples))
    (let ((path (%fixture-path (getf sample :name))))
      (with-open-file (out path :direction :output :if-exists :supersede
                                :if-does-not-exist :create)
        (write-string (%encoded-text sample) out)
        (terpri out))
      (format t "~&recorded ~a~%" path))))

(defun %check ()
  (let ((failures 0))
    (dolist (sample (%samples))
      (let* ((name (getf sample :name))
             (path (%fixture-path name))
             (kind (getf sample :kind))
             (expected (string-trim '(#\Space #\Tab #\Newline)
                                    (uiop:read-file-string path)))
             (fresh (%encoded-text sample))
             (round-trip (%round-trip-text expected kind)))
        (unless (string= fresh expected)
          (incf failures)
          (format t "~&FAIL ~a: fresh encoding differs~%  expected: ~a~%  actual:   ~a~%"
                  name expected fresh))
        (unless (string= round-trip expected)
          (incf failures)
          (format t "~&FAIL ~a: decode/encode round trip differs~%  expected: ~a~%  actual:   ~a~%"
                  name expected round-trip))
        (when (and (eq kind :event)
                   (not (typep (eikonal.harness.native.session:decode-event
                                (%keyword-keys
                                 (eikonal.harness.util.json:json-parse expected)))
                               (getf sample :class))))
          (incf failures)
          (format t "~&FAIL ~a: decoded to the wrong class~%" name))
        (format t "~&ok   ~a~%" name)))
    (if (zerop failures)
        (format t "~&WIRE-FIXTURES ok (~d samples)~%" (length (%samples)))
        (progn
          (format t "~&WIRE-FIXTURES failed (~d mismatches)~%" failures)
          (sb-ext:exit :code 1)))))

(if *record-p*
    (%record)
    (%check))
