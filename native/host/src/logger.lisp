;;;; logger.lisp --- the host's log sink
;;;;
;;;; Native services call `(logger-warn logger "~a" condition)` and friends:
;;;; the first argument is a logger facade, the second a Common Lisp format
;;;; control string, and the rest its arguments.  The facade carries the name a
;;;; message is reported under and the service that owns the sink.
;;;
;;;; The sink is a function of one MESSAGE; a host supplies it, and a test can
;;;; supply one that collects messages instead.  The service keeps the last
;;;; BUFFER-SIZE messages regardless, which is what makes a failed boot
;;;; diagnosable after the sink has been torn down.
;;;;
;;;; The rendered message TEXT is redacted with the same credential rules the
;;;; session writer uses before it enters the buffer or the sink.  ARGS keeps
;;;; the raw format inputs for in-process facades, so a sink that needs a
;;;; structured record should derive labels from TEXT or redact its own copy.

(in-package #:eikonal.harness.native.host)

;;; ---------------------------------------------------------------------------
;;; Levels
;;; ---------------------------------------------------------------------------

(defconstant +log-error+ 0)
(defconstant +log-info+ 1)
(defconstant +log-warn+ 2)
(defconstant +log-debug+ 3)

(defun level-type (level)
  (case level
    (0 :error)
    (1 :info)
    (2 :warn)
    (otherwise :debug)))

(defun level-admitted-p (threshold level)
  "Whether a logger at THRESHOLD admits LEVEL.

The level numbers are not ordered by severity — error 0, info 1, warn 2,
debug 3 — so a threshold is read as the *name* it denotes: +LOG-WARN+ admits
errors and warnings, +LOG-INFO+ additionally admits info, +LOG-DEBUG+ admits
everything, and +LOG-ERROR+ only errors.  A non-standard numeric threshold falls
back to the numeric comparison."
  (cond
    ((= threshold +log-debug+) t)
    ((= threshold +log-info+)
     (member level (list +log-error+ +log-info+ +log-warn+)))
    ((= threshold +log-warn+)
     (member level (list +log-error+ +log-warn+)))
    ((= threshold +log-error+) (= level +log-error+))
    (t (<= level threshold))))

;;; ---------------------------------------------------------------------------
;;; Messages and the service
;;; ---------------------------------------------------------------------------

(defstruct (message (:constructor make-message
                                  (&key sn ts name type level text args fiber)))
  "One rendered log record."
  (sn 0)
  (ts 0)
  (name "host" :type string)
  (type :info :type keyword)
  (level +log-info+)
  (text "" :type string)
  (args '() :type list)
  (fiber nil))

(defclass logger-service ()
  ((sink :initarg :sink :initform nil :accessor logger-service-sink)
   (messages :initform '() :accessor logger-service-messages)
   (buffer-size :initarg :buffer-size :initform 1000
                :accessor logger-service-buffer-size)
   (threshold :initarg :threshold :initform +log-debug+
              :accessor logger-service-threshold)
   (sn :initform 0 :accessor logger-service-sn)
   (lock :initform (sb-thread:make-mutex :name "native host logger")
         :reader logger-service-lock))
  (:documentation
   "A bounded message buffer plus the sink a host installs.

THRESHOLD is the most verbose level exported: the default admits every level,
and a host that wants quiet sets it to +LOG-WARN+ or +LOG-ERROR+."))

(defun logger-service-p (value)
  (typep value 'logger-service))

(defun make-logger-service (&key sink (threshold +log-debug+) (buffer-size 1000))
  "A fresh logging service.

SINK receives one MESSAGE per admitted record.  It runs outside the service
lock, so a sink that logs again cannot deadlock against its own service."
  (make-instance 'logger-service :sink sink :threshold threshold
                                 :buffer-size buffer-size))

(defun %push-message (service message)
  (let ((buffer (nconc (logger-service-messages service) (list message))))
    (when (> (length buffer) (logger-service-buffer-size service))
      (setf buffer (last buffer (logger-service-buffer-size service))))
    (setf (logger-service-messages service) buffer))
  nil)

(defun %render-log (control arguments)
  "CONTROL and ARGUMENTS as one line.

A string is a Common Lisp format control string; with no arguments it is taken
as written, which is what a caller passing an already formatted message means.
A condition (or any non-string) is printed with PRINC and any arguments follow
it, space separated."
  (cond
    ((stringp control)
     (if arguments
         (apply #'format nil control arguments)
         control))
    ((typep control 'condition)
     (princ-to-string control))
    (t
     (let ((text (princ-to-string control)))
       (if arguments
           (format nil "~a ~{~a~^ ~}" text (mapcar #'princ-to-string arguments))
           text)))))

(defun logger-service-log (service level name control arguments
                           &key (fiber nil) threshold)
  "Render CONTROL/ARGUMENTS at LEVEL, buffer it, and call the sink.

Answers the MESSAGE, or NIL when THRESHOLD (default: the service's) drops it."
  (let ((threshold (or threshold (logger-service-threshold service))))
    (when (not (level-admitted-p threshold level))
      (return-from logger-service-log nil)))
  (let (message)
    (sb-thread:with-mutex ((logger-service-lock service))
      (setf message
            (make-message :sn (incf (logger-service-sn service))
                          :ts (get-universal-time)
                          :name (if (stringp name) name (princ-to-string name))
                          :type (level-type level)
                          :level level
                          :text (redact-text (%render-log control arguments))
                          :args (cons control arguments)
                          :fiber fiber))
      (%push-message service message))
    (let ((sink (logger-service-sink service)))
      (when sink
        (funcall sink message)))
    message))

(defun logger-service-clear (service)
  "Forget every buffered message of SERVICE."
  (sb-thread:with-mutex ((logger-service-lock service))
    (setf (logger-service-messages service) '()))
  nil)

;;; ---------------------------------------------------------------------------
;;; The facade
;;; ---------------------------------------------------------------------------

(defclass logger ()
  ((name :initarg :name :initform "host" :accessor logger-name)
   (level :initarg :level :initform nil :accessor logger-level)
   (service :initarg :service :accessor logger-service)
   (context :initarg :context :initform nil :accessor logger-context))
  (:documentation
   "A named view of one logging service.

LEVEL, when set, overrides the service's threshold for messages logged through
this facade; NIL defers to the service."))

(defun logger-p (value)
  (typep value 'logger))

(defun make-logger (&key (name "host") level service context)
  "A logger facade over SERVICE, named NAME."
  (make-instance 'logger :name name :level level :service service
                         :context context))

(defun %logger-emit (logger level control arguments)
  ;; The facade names the subsystem; the fiber is filled in by a host that
  ;; wants the message tied to a disposal boundary.  It is not needed to render
  ;; or buffer a record, so the logger does not reach into the context here.
  (logger-service-log (logger-service logger) level
                      (logger-name logger) control arguments
                      :threshold (logger-level logger))
  nil)

(defun logger-error (logger control &rest arguments)
  "Log CONTROL at ERROR level.  CONTROL is a format control string."
  (%logger-emit logger +log-error+ control arguments))

(defun logger-warn (logger control &rest arguments)
  "Log CONTROL at WARN level.  CONTROL is a format control string."
  (%logger-emit logger +log-warn+ control arguments))

(defun logger-info (logger control &rest arguments)
  "Log CONTROL at INFO level.  CONTROL is a format control string."
  (%logger-emit logger +log-info+ control arguments))

(defun logger-debug (logger control &rest arguments)
  "Log CONTROL at DEBUG level.  CONTROL is a format control string."
  (%logger-emit logger +log-debug+ control arguments))
