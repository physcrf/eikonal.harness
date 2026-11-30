;;;; logger.lisp --- logging facade, exporters, and formatting
;;;;
;;;; Port of vendor/cordis/src/logger.ts.
;;;;
;;;; The original makes the logger service a callable object so that
;;;; `ctx.logger()` creates a named facade and `ctx.logger.info(...)` logs with
;;;; the caller's fiber name.  Common Lisp has no such call syntax, so the
;;;; facade is created by CONTEXT-LOGGER and the convenience methods are the
;;;; LOGGER-* functions.

(in-package #:cordis)

;;; ---------------------------------------------------------------------------
;;; Levels
;;; ---------------------------------------------------------------------------

(defconstant +log-error+ 0)
(defconstant +log-info+ 1)
(defconstant +log-warn+ 2)
(defconstant +log-debug+ 3)

;;; ---------------------------------------------------------------------------
;;; Messages and exporters
;;; ---------------------------------------------------------------------------

(defstruct (message (:constructor make-message (&key sn ts name type level args fiber)))
  "Structured log record delivered to exporters."
  (sn 0)
  (ts 0)
  (name "" :type string)
  (type :info :type keyword)
  (level +log-info+)
  (args '() :type list)
  (fiber nil))

(defstruct (exporter (:constructor make-exporter
                                   (&key colors max-length levels formatters export-fn)))
  "Sink receiving structured log messages.

COLORS is NIL or an integer selecting the palette.  LEVELS maps a logger name,
or :DEFAULT, to the minimum exported level.  FORMATTERS overrides individual
printf placeholders.  EXPORT-FN receives a MESSAGE."
  (colors nil)
  (max-length nil)
  (levels nil)
  (formatters nil)
  (export-fn nil))

;;; ---------------------------------------------------------------------------
;;; Palette
;;; ---------------------------------------------------------------------------

(defparameter *c16* #(6 2 3 4 5 1)
  "ANSI 16-colour palette indexes used for logger name colouring.")

(defparameter *c256*
  #(20 21 26 27 32 33 38 39 40 41 42 43 44 45 56 57 62 63 68 69 74 75 76 77
    78 79 80 81 92 93 98 99 112 113 129 134 135 148 149 160 161 162 163 164
    165 166 167 168 169 170 171 172 173 178 179 184 185 196 197 198 199 200
    201 202 203 204 205 206 207 208 209 214 215 220 221)
  "ANSI 256-colour palette indexes used for logger name colouring.")

(defun %int32 (value)
  "Wrap VALUE into the signed 32-bit range, as JavaScript's `hash |= 0` does."
  (let ((wrapped (logand value #xFFFFFFFF)))
    (if (>= wrapped #x80000000)
        (- wrapped #x100000000)
        wrapped)))

(defun logger-code (name level)
  "Pick an ANSI palette index for NAME.

LEVEL selects the palette the way the original passes an exporter's `colors`
setting: NIL or 0 yields no colour, 2 or more the 256-colour palette, and
anything else the 16-colour palette."
  (let* ((colors (cond ((or (null level) (eql level 0)) #())
                       ((>= level 2) *c256*)
                       (t *c16*)))
         (hash 0))
    (dotimes (index (length name))
      (setf hash (%int32 (+ (* hash 7) (char-code (char name index)) 13))))
    (when (plusp (length colors))
      (aref colors (mod (abs hash) (length colors))))))

(defun logger-color (exporter code value &optional (decoration ""))
  "Wrap VALUE in the ANSI colour for CODE, unless EXPORTER disables colours."
  (let ((colors (exporter-colors exporter)))
    (if (and colors (not (eql colors 0)))
        (format nil "~c[3~a~am~a~c[0m"
                #\Escape
                (if (< code 8) (princ-to-string code) (format nil "8;5;~a" code))
                (if (>= colors 2) decoration "")
                value
                #\Escape)
        (princ-to-string value))))

(defun %to-number (value)
  "Coerce VALUE to a number, defaulting to 0.

Stands in for JavaScript's `Number(value)`, which coerces numbers and numeric
strings.  No attempt is made to parse arbitrary strings."
  (if (numberp value) value 0))

(defparameter *default-formatters*
  (let ((table (make-hash-table)))
    (setf (gethash #\s table)
          (lambda (value exporter message)
            (declare (ignore exporter message))
            (princ-to-string value)))
    (setf (gethash #\d table)
          (lambda (value exporter message)
            (declare (ignore exporter message))
            (princ-to-string (truncate (%to-number value)))))
    (setf (gethash #\i table) (gethash #\d table))
    (setf (gethash #\f table)
          (lambda (value exporter message)
            (declare (ignore exporter message))
            (princ-to-string (coerce (%to-number value) 'single-float))))
    (setf (gethash #\o table)
          (lambda (value exporter message)
            (declare (ignore exporter message))
            (princ-to-string value)))
    (setf (gethash #\O table) (gethash #\o table))
    (setf (gethash #\c table) (lambda (value exporter message)
                                (declare (ignore value exporter message))
                                ""))
    (setf (gethash #\C table)
          (lambda (value exporter message)
            (logger-color exporter
                          (logger-code (message-name message) (exporter-colors exporter))
                          value)))
    table)
  "Built-in printf placeholders used by FORMAT-LOG.

`%o`/`%O` print with PRINC-TO-STRING rather than JSON, since Common Lisp has no
JSON representation.  `%d`/`%i` truncate and `%f` coerces to a float, matching
the original's numeric coercion.")

(defun %formatter (exporter character)
  "Resolve a printf placeholder, preferring the exporter's own table."
  (or (and (exporter-formatters exporter)
           (gethash character (exporter-formatters exporter)))
      (gethash character *default-formatters*)))

(defun format-log (exporter message)
  "Render MESSAGE for EXPORTER as a printf-style string.

An `Error` first argument is expanded to its text and prefixed with `%s`; a
non-string first argument is prefixed with `%o`.  Each resulting line is
clamped to the exporter's MAX-LENGTH (10240 by default)."
  (let ((args (copy-list (message-args message))))
    (cond ((typep (car args) 'error)
           (setf (car args) (princ-to-string (car args)))
           (push "%s" args))
          ((not (stringp (car args)))
           (push "%o" args)))
    (let ((control (pop args)))
      (let ((output
              (with-output-to-string (stream)
                (loop with index = 0
                      with length = (length control)
                      while (< index length)
                      do (let ((character (char control index)))
                           (cond
                             ((and (char= character #\%)
                                   (< (1+ index) length))
                              (let ((specifier (char control (1+ index))))
                                (if (char= specifier #\%)
                                    (progn (write-char #\% stream) (incf index 2))
                                    (let ((formatter (%formatter exporter specifier)))
                                      (if formatter
                                          (progn
                                            (write-string
                                             (funcall formatter (pop args) exporter message)
                                             stream)
                                            (incf index 2))
                                          (progn (write-char character stream)
                                                 (incf index)))))))
                             (t (write-char character stream) (incf index)))))
                (dolist (arg args)
                  (write-char #\Space stream)
                  (write-string
                   (if (and arg (not (stringp arg)))
                       (funcall (%formatter exporter #\o) arg exporter message)
                       (princ-to-string arg))
                   stream)))))
        (let ((max-length (or (exporter-max-length exporter) 10240)))
          (format nil "~{~a~^~%~}"
                  (mapcar (lambda (line)
                            (if (> (length line) max-length)
                                (concatenate 'string (subseq line 0 max-length) "...")
                                line))
                          (split-lines output))))))))

;;; ---------------------------------------------------------------------------
;;; Logger facade
;;; ---------------------------------------------------------------------------

(defclass logger ()
  ((name :initarg :name :initform "cordis" :accessor logger-name)
   (level :initarg :level :initform nil :accessor logger-level)
   (meta :initarg :meta :initform nil :accessor logger-meta)
   (service :initarg :service :accessor logger-service))
  (:documentation "Named logging facade for one subsystem."))

(defmethod print-object ((logger logger) stream)
  "Print LOGGER as its name and its own level.

A NIL level means the facade defers to each exporter's threshold, so the part
is omitted rather than printed as a level."
  (print-unreadable-object (logger stream :type t :identity t)
    (format stream "~a~@[ level ~a~]" (logger-name logger) (logger-level logger))))

(defun %lookup-level (levels key)
  "Return (VALUES LEVEL T) when LEVELS declares KEY.

LEVELS is either a hash table — what this port's own callers build — or the plist a
bundled configuration carries, since a deployment's `levels' member is plain data;
reading that with GETHASH alone would signal on the first log line."
  (cond ((null levels) (values nil nil))
        ((hash-table-p levels) (gethash key levels))
        ((consp levels)
         (let ((cell (loop for (name value) on levels by #'cddr
                           when (equal name key) return (cons value t))))
           (if cell (values (car cell) t) (values nil nil))))
        (t (values nil nil))))

(defun logger-exporter-threshold (logger exporter)
  "Minimum level EXPORTER accepts for LOGGER.

Resolution order is the original's: the exporter's per-name level, then its
:DEFAULT, then the logger's own level, then INFO."
  (multiple-value-bind (value present)
      (%lookup-level (exporter-levels exporter) (logger-name logger))
    (when present (return-from logger-exporter-threshold value)))
  (multiple-value-bind (value present)
      (%lookup-level (exporter-levels exporter) :default)
    (when present (return-from logger-exporter-threshold value)))
  (or (logger-level logger) +log-info+))

(defun logger-log (logger type level args)
  "Emit ARGS to every exporter whose threshold admits LEVEL.

Thresholds are resolved per exporter, so one call can reach some exporters and
not others."
  (let* ((service (logger-service logger))
         (sn (sb-thread:with-mutex ((logger-service-counter-lock service))
               (incf (logger-service-sn-message service))))
         ;; The original stamps `Date.now()' (milliseconds).  A whole-second stamp
         ;; here made the console exporter's `show-diff' subtract seconds from
         ;; milliseconds.
         (ts (cosmokit:now-milliseconds))
         (fiber (getf (logger-meta logger) :fiber)))
    (loop for exporter being the hash-values of (logger-service-exporters service)
          when (>= (logger-exporter-threshold logger exporter) level)
            do (funcall (exporter-export-fn exporter)
                        (make-message :sn sn :ts ts
                                      :name (logger-name logger)
                                      :type type :level level
                                      :args args :fiber fiber)))
    nil))

(defun logger-emit (logger type level args)
  "Deliver ARGS at LEVEL, expanding a lone aggregate error first.

The original also unwraps a JavaScript error's `cause` before that test; a
Common Lisp condition has no conventional cause slot, so only the aggregate
case is portable and that is all this port reproduces."
  (if (and (= (length args) 1)
           (typep (first args) 'aggregate-error))
      (dolist (member (aggregate-error-errors (first args)))
        (logger-emit logger type level (list member)))
      (logger-log logger type level args)))

(defun logger-error (logger control &rest args)
  "Log CONTROL at ERROR level."
  (logger-emit logger :error +log-error+ (cons control args)))

(defun logger-warn (logger control &rest args)
  "Log CONTROL at WARN level."
  (logger-emit logger :warn +log-warn+ (cons control args)))

(defun logger-info (logger control &rest args)
  "Log CONTROL at INFO level."
  (logger-emit logger :info +log-info+ (cons control args)))

(defun logger-debug (logger control &rest args)
  "Log CONTROL at DEBUG level."
  (logger-emit logger :debug +log-debug+ (cons control args)))

;;; ---------------------------------------------------------------------------
;;; Logger service
;;; ---------------------------------------------------------------------------

(defclass logger-service ()
  ((ctx :initarg :ctx :accessor logger-service-ctx)
   (buffer-size :initform 1000 :accessor logger-service-buffer-size)
   (buffer :initform '() :accessor logger-service-buffer)
   (sn-message :initform 0 :accessor logger-service-sn-message)
   (sn-exporter :initform 0 :accessor logger-service-sn-exporter)
   ;; Tool bodies run on lparallel workers and log through this service, so the
   ;; sequence counters and the buffer are shared by more than the driver
   ;; thread.  Two locks rather than one: a message push must not nest inside
   ;; the counter held across the exporter calls, or the default buffering
   ;; exporter would deadlock on its own service.
   (counter-lock :initform (sb-thread:make-mutex :name "cordis logger counters")
                 :reader logger-service-counter-lock)
   (buffer-lock :initform (sb-thread:make-mutex :name "cordis logger buffer")
                :reader logger-service-buffer-lock)
   (exporters :initform (make-hash-table) :accessor logger-service-exporters))
  (:documentation
   "Built-in logging service.

Call CONTEXT-LOGGER to create a named facade.  A default exporter retains the
last BUFFER-SIZE messages."))

(defmethod print-object ((service logger-service) stream)
  "Print SERVICE as its exporter count and how many messages it is holding."
  (print-unreadable-object (service stream :type t :identity t)
    (format stream "~d exporter~:p, ~d buffered"
            (hash-table-count (logger-service-exporters service))
            (length (logger-service-buffer service)))))

(defun logger-service-push-message (service message)
  "Append MESSAGE to SERVICE's buffer, dropping the oldest beyond its size.

The read-modify-write of the list is why the lock exists: two workers that both
read the same buffer and nconc their own message would otherwise lose one of
them."
  (sb-thread:with-mutex ((logger-service-buffer-lock service))
    (let ((buffer (nconc (logger-service-buffer service) (list message))))
      (when (> (length buffer) (logger-service-buffer-size service))
        (setf buffer (last buffer (logger-service-buffer-size service))))
      (setf (logger-service-buffer service) buffer)
      nil)))

(defun logger-service-add-exporter (ctx exporter)
  "Register EXPORTER for CTX's logging service.

The exporter is owned by CTX's fiber, so it is removed when that fiber unloads.
CTX is explicit because the original relies on the traceable proxy to rebind
`this.ctx` to the registering plugin."
  (fiber-effect
   (context-fiber ctx)
   (lambda ()
     (let* ((service (context-logger-service ctx))
            (id (sb-thread:with-mutex ((logger-service-counter-lock service))
             (incf (logger-service-sn-exporter service)))))
       (setf (gethash id (logger-service-exporters service)) exporter)
       (lambda ()
         (remhash id (logger-service-exporters service))
         nil)))
   "ctx.logger.exporter()"))

(defmethod service-resolve-config ((service logger-service) ctx
                                   &optional base head)
  "Merge the `logger` intercept entries visible from CTX.

The logging service extends nothing, so the default method has no service name
to look up and would walk the chain for the wrong key.  The original hits the
same wall and hardcodes `logger`; here it is a method.  No caller passes BASE
or HEAD, and ignoring them is better than accepting values that do nothing."
  (declare (ignore service base head))
  (plist-merge (%intercept-configs ctx 'logger)))

(defun make-logger-service (ctx)
  "Create the logging service for CTX with its default buffering exporter."
  (let ((service (make-instance 'logger-service :ctx ctx)))
    ;; Install the service first: the exporter below is registered through it.
    (setf (context-logger-service ctx) service)
    (logger-service-add-exporter
     ctx
     (make-exporter :colors 3
                    :export-fn (lambda (message)
                                 (logger-service-push-message service message))))
    service))

(defun context-logger (ctx &optional name)
  "Create a named logger facade for CTX.

NAME defaults to the `logger` intercept config's name, then to the hyphenated
name of CTX's fiber.  The facade carries that fiber as metadata."
  (let* ((service (context-logger-service ctx))
         (config (service-resolve-config service ctx))
         (fiber (context-fiber ctx)))
    (make-instance 'logger
                   :name (or name (getf config :name) (hyphenate (fiber-name fiber)))
                   :level (getf config :level)
                   :meta (list :fiber fiber)
                   :service service)))

(defun context-log-error (ctx condition)
  "Report CONDITION through CTX's logger without letting logging failures
escape; used on teardown paths where the original also swallows them."
  (ignore-errors
    (logger-error (context-logger ctx) condition))
  nil)
