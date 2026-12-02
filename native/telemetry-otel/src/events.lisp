;;;; events.lisp --- the ordinary event record a caller may export
;;;;
;;;; Port of `OTelEventRecord' in `packages/telemetry/otel/src/event-log.ts': the one
;;;; record shape a product event uses, and the scalar rule its attributes follow.

(in-package #:eikonal.harness.native.telemetry-otel)

(defun event-scalar-p (value)
  "Whether VALUE is one of the scalars an event attribute may carry."
  (or (stringp value) (numberp value) (eq value t) (eq value :false)))

(defun valid-event-attributes-p (attributes)
  "Whether ATTRIBUTES is an alist of scalars, or of objects of scalars.

One nesting level only: an attribute object's values are scalars, never another
object or an array."
  (cond
    ((null attributes) t)
    ((not (consp attributes)) nil)
    (t
     (loop for entry in attributes
           always (and (consp entry)
                       (stringp (car entry))
                       (let ((value (cdr entry)))
                         (cond
                           ((event-scalar-p value) t)
                           ((consp value)
                            (loop for inner in value
                                  always (and (consp inner)
                                              (stringp (car inner))
                                              (event-scalar-p (cdr inner)))))
                           (t nil))))))))

(defun normalize-event-record (record)
  "RECORD validated and defaulted for one export.

RECORD is `(:event-name NAME :body TEXT :timestamp MILLIS [:severity NUMBER]
[:attributes ALIST])'.  The body is never a prompt, response, credential, or file
contents — this function can only check that it is a string, which is the caller's
promise to keep it so."
  (let ((name (getf record :event-name))
        (body (getf record :body))
        (timestamp (getf record :timestamp))
        (severity (getf record :severity))
        (attributes (getf record :attributes)))
    (unless (and (stringp name) (plusp (length name)))
      (error "telemetry: an event needs a non-empty eventName"))
    (unless (stringp body)
      (error "telemetry: an event needs a body string"))
    (unless (and (integerp timestamp) (not (minusp timestamp)))
      (error "telemetry: an event needs a non-negative Unix-millisecond timestamp"))
    (unless (or (null severity) (and (integerp severity) (<= 1 severity 24)))
      (error "telemetry: an event severity must be an OTel severity number"))
    (unless (valid-event-attributes-p attributes)
      (error "telemetry: event attributes must be scalars or objects of scalars"))
    (list :event-name name
          :body body
          :timestamp timestamp
          ;; An omitted severity is INFO, which is OTel's 9.
          :severity (or severity 9)
          :attributes (or attributes '()))))
