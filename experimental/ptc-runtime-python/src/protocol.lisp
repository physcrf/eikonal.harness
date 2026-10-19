;;;; protocol.lisp --- the child's frames, validated as hostile input
;;;;
;;;; Port of `validateChildFrame' in
;;;; `packages/experimental/ptc-runtime-python/src/protocol.ts'.  Model code runs inside the
;;;; Python program and can write anything on the same file descriptor, so every inbound frame is
;;;; rebuilt from the members that survive validation — never passed through.  A forged truthy
;;;; `truncated', for instance, would silence the host's log capture for the rest of the run.
;;;;
;;;; Differences from the original:
;;;;   Frames are string-keyed plists
;;;;     They are JSON, so `JSON-OBJECT-FIELD' reads them.  A validated frame is the port's own
;;;;     keyword plist.
;;;;   A non-lossless number is found by walking
;;;;     JavaScript's `1e400' arrives as Infinity and `-0' survives JSON.parse; this port's parser
;;;;     refuses both outright, but a frame assembled in Lisp could still hold one, so the scan is
;;;;     kept.

(in-package #:eikonal.harness.experimental.ptc-runtime-python)

(defparameter +protocol-fd+ 3
  "The file descriptor the framed channel uses, from the child's perspective.")

(defparameter +done-error-kinds+
  '("exception" "invalid-output" "output-limit" "timeout")
  "The failure kinds a `done' frame may carry.")

(defun %finite-number-p (value)
  (and (realp value)
       (or (not (floatp value))
           (and (not (sb-ext:float-nan-p value))
                (not (sb-ext:float-infinity-p value))))))

(defun %negative-zero-p (value)
  (and (floatp value) (zerop value) (minusp (float-sign value))))

(defun non-lossless-number-p (value)
  "Whether VALUE holds a number JSON cannot carry losslessly.

A non-finite float (an Infinity from `1e400') and a negative zero both qualify: the first cannot
be written back, and the second re-serializes as `0', colliding with a real zero."
  (cond
    ((and (realp value) (not (consp value)))
     (or (not (%finite-number-p value)) (%negative-zero-p value)))
    ((eikonal.harness.util.json:json-object-p value)
     (loop for (nil item) on value by #'cddr
           thereis (non-lossless-number-p item)))
    ((listp value)
     (some #'non-lossless-number-p value))
    ((and (vectorp value) (not (stringp value)))
     (loop for item across value thereis (non-lossless-number-p item)))
    (t nil)))

(defun validate-child-frame (frame)
  "FRAME rebuilt if it is one the child may send, else NIL.

A frame that fails any rule is dropped: the honest child never sends one, so a malformed frame is
either a bug or a forgery, and both must not change the host's state."
  (when (eikonal.harness.util.json:json-object-p frame)
    (let ((type (eikonal.harness.util.json:json-object-field frame "type")))
      (cond
        ((equal type "boot-ack") (list :type :boot-ack))
        ((equal type "log")
         (let ((text (eikonal.harness.util.json:json-object-field frame "text")))
           (when (stringp text)
             ;; Rebuilt rather than passed through: only the literal `true' counts, so a forged
             ;; truthy value cannot silence capture.
             (append (list :type :log :text text)
                     (when (eq (eikonal.harness.util.json:json-object-field frame "truncated") t)
                       (list :truncated t))
                     (when (eq (eikonal.harness.util.json:json-object-field frame "open") t)
                       (list :open t))))))
        ((equal type "call")
         (let ((id (eikonal.harness.util.json:json-object-field frame "id"))
               (global (eikonal.harness.util.json:json-object-field frame "global"))
               (name (eikonal.harness.util.json:json-object-field frame "name")))
           (when (and (realp id) (%finite-number-p id) (not (%negative-zero-p id))
                      (stringp global) (stringp name)
                      ;; A present argument is required: the honest child always sends one, and
                      ;; `undefined' would bypass the lossless-JSON boundary.
                      (member "args" (loop for (key nil) on frame by #'cddr collect key)
                              :test #'equal))
             (let ((arguments (eikonal.harness.util.json:json-object-field frame "args")))
               (unless (non-lossless-number-p arguments)
                 (list :type :call :id id :global global :name name :args arguments))))))
        ((equal type "done")
         (let ((value (eikonal.harness.util.json:json-object-field frame "value"))
               (error (eikonal.harness.util.json:json-object-field frame "error"))
               (value-p (member "value" (loop for (key nil) on frame by #'cddr collect key)
                                :test #'equal)))
           (cond
             ((null error)
              (append (list :type :done) (when value-p (list :value value))))
             ;; A forged frame may carry both; both are preserved, and a consumer checks `error'
             ;; first.  Dropping either would guess which one the child meant.
             ((eikonal.harness.util.json:json-object-p error)
              (let ((kind (eikonal.harness.util.json:json-object-field error "kind"))
                    (message (eikonal.harness.util.json:json-object-field error "message")))
                (when (and (member kind +done-error-kinds+ :test #'equal)
                           (stringp message))
                  (append (list :type :done)
                          (when value-p (list :value value))
                          (list :error (list :kind kind :message message)))))))))))))
