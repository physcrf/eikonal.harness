;;;; request-extensions.lisp --- plugin-contributed top-level request fields
;;;;
;;;; Port of `common/request-extensions.ts`.  It is the last step before a wire
;;;; request is sent: ask the registry for the fields plugins own, refuse a field
;;;; that would overwrite one the protocol set, and hand back the payload plus the
;;;; commit to run only after the provider accepted it.
;;;;
;;;;   result  (:payload "…" :accept FN)
;;;;
;;;; Two differences from the original:
;;;;
;;;;   The payload is built here
;;;;     `JSON.stringify({...body, ...extensions.fields})` merges the base request
;;;;     with the contributed fields and renders it.  The merge is the same
;;;;     append, because a collision was refused just above; EIKONAL.HARNESS.UTIL.JSON renders
;;;;     it.  Both the base body and the fields are wire-keyed plists, so the keys
;;;;     are strings and the collision check compares them with EQUAL.
;;;;
;;;;   Preparation and acceptance are synchronous
;;;;     Both are awaited upstream.  A provider here answers a value rather than a
;;;;     promise, so the commit runs when it is called; the memoization that makes
;;;;     a repeated acceptance join one settlement lives in the registry, which is
;;;;     where it belongs.

(in-package #:eikonal.harness.native.llm-deepseek)

(defun %extension-failure (message cause)
  "One REQUEST_EXTENSION failure carrying CAUSE."
  (eikonal.harness.native.llm:make-llm-error message "REQUEST_EXTENSION" :cause cause))

(defun %extension-field-names (fields)
  "The top-level names FIELDS states, in order."
  (loop for (key) on fields by #'cddr collect key))

(defun %base-states-field-p (body field)
  "Whether the base request BODY already states the top-level FIELD.

This is `Object.hasOwn`: a field the protocol set is refused even when its value
would be replaced by an equal one, because the protocol owns it."
  (loop for (key) on body by #'cddr
        thereis (equal key field)))

(defun prepare-request-extensions (body options prepare)
  "Prepare the plugin-contributed fields for one exact wire request.

BODY is the serialized protocol request before extension fields, OPTIONS the
request identity, purpose, and cancellation, and PREPARE the contributor registry
captured for this adapter.  Answers a plist carrying :PAYLOAD, the JSON text to
send, and :ACCEPT, the commit to invoke only after a successful HTTP response.

Preparation and acceptance failures both keep the REQUEST_EXTENSION category, so
a caller routes on one code across both DeepSeek protocols."
  (let* ((extensions (handler-case (funcall prepare (list* :body body options))
                       (error (condition)
                         (error (%extension-failure
                                 "DeepSeek request extension preparation failed"
                                 condition)))))
         (fields (eikonal.harness.native.deepseek-llm-api-extensions:api-extensions-fields extensions)))
    (dolist (field (%extension-field-names fields))
      (when (%base-states-field-p body field)
        (error (eikonal.harness.native.llm:make-llm-error
                (format nil "DeepSeek request extension field ~a collides with the base request"
                        (eikonal.harness.util.json:json-stringify field))
                "REQUEST_EXTENSION"))))
    (list :payload (eikonal.harness.util.json:json-stringify (append body fields))
          :accept (lambda ()
                    (handler-case
                        (funcall (eikonal.harness.native.deepseek-llm-api-extensions:api-extensions-accept
                                  extensions))
                      (error (condition)
                        (error (%extension-failure
                                "DeepSeek request extension acceptance failed"
                                condition))))))))
