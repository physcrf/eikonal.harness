;;;; logger-console.lisp --- the console exporter
;;;;
;;;; Port of `vendor/logger-console/src/shared.ts`, minus the Node entry listed
;;;; below.
;;;;
;;;; One line per message: a timestamp, the message's level tag, the logger name
;;;; in a colour derived from that name, and the formatted body with every
;;;; continuation line indented under the first.
;;;;
;;;; The exporter is a class upstream and a structure here.  This port's EXPORTER
;;;; is a struct carrying an EXPORT-FN, so MAKE-CONSOLE-EXPORTER builds one; the
;;;; state the original keeps on the instance, the timestamp the next message's
;;;; delta is measured from, lives in that closure instead.  The original's
;;;; public `render` method is therefore private here, because there is no object
;;;; for a caller to hold the state in.
;;;;
;;;; Not ported, with the reason:
;;;;
;;;;   index.ts
;;;;     The Node entry.  It overrides the `%o` and `%O` placeholders with
;;;;     `util.inspect`, and takes its colour default from `supports-color`, which
;;;;     asks the terminal.  FORMAT-LOG here already prints a value with
;;;;     PRINC-TO-STRING, and nothing in this port inspects a terminal, so the
;;;;     base class is the whole exporter and its colour default is off.
;;;;
;;;;   ConsoleExporter.Config
;;;;     The schemastery schema.  It is what the loader validates the config
;;;;     against and where two of the defaults come from; no ported plugin
;;;;     declares one yet, so the defaults are supplied in code here and the
;;;;     config is read field by field.

(in-package #:cordis-logger-console)

;;; ---------------------------------------------------------------------------
;;; The line
;;; ---------------------------------------------------------------------------

(defparameter +default-show-time+ "yyyy-MM-dd hh:mm:ss "
  "The timestamp template a console exporter starts with.

A DEFPARAMETER rather than a DEFCONSTANT because the value is a string; SBCL
compares a redefined constant by EQL and two equal strings never are.")

(defparameter +timestamp-color+ 8
  "Palette index the timestamp is coloured with.

Fixed rather than derived from a name: the timestamp belongs to no logger, and
the original picks the one palette slot that reads as neutral.")

(defun %pad (text width side)
  "TEXT padded with spaces to WIDTH on SIDE, or TEXT when it is already wider.

`padEnd` and `padStart`, which do nothing to a string that already reaches the
width.  WIDTH counts the ANSI escapes in TEXT, which is why the caller adds them
into the width it asks for."
  (if (<= width (length text))
      text
      (let ((filler (make-string (- width (length text)) :initial-element #\Space)))
        (ecase side
          (:start (concatenate 'string filler text))
          (:end (concatenate 'string text filler))))))

(defun %indent-continuations (text indent)
  "TEXT with INDENT spaces after every newline.

`text.replace(/\\n/g, '\\n' + ' '.repeat(indent))`, which also means a trailing
newline leaves a line of nothing but spaces, exactly as the original writes it."
  (let ((filler (make-string indent :initial-element #\Space)))
    (with-output-to-string (out)
      (loop for character across text
            do (write-char character out)
               (when (char= character #\Newline)
                 (write-string filler out))))))

(defun %render (exporter message show-time show-diff label previous-timestamp)
  "The line MESSAGE renders as for EXPORTER.

PREVIOUS-TIMESTAMP is the timestamp the delta is measured from, which the caller
owns and advances; the original reads and writes the field on itself."
  (let* ((prefix (format nil "[~c]"
                         (char-upcase (char (string (cordis:message-type message)) 0))))
         (space (make-string (or (getf label :margin) 1) :initial-element #\Space))
         ;; The tag is three characters wide, so a continuation line starts under
         ;; the text that follows it.
         (indent (+ 3 (length space)))
         (output ""))
    (when (plusp (length show-time))
      ;; The indent grows by the template's own length, not by the rendered
      ;; text's: a `yy` template renders wider than it is written.
      (incf indent (length show-time))
      (setf output (concatenate 'string output
                                (cordis:logger-color exporter +timestamp-color+
                                                     (cosmokit:time-template show-time)))))
    (let* ((name (cordis:message-name message))
           (code (cordis:logger-code name (cordis:exporter-colors exporter)))
           (coloured (cordis:logger-color exporter code name ";1"))
           ;; The escapes a coloured name carries are width the reader does not
           ;; see, so they are added to the column the name is padded to.
           (pad-length (+ (or (getf label :width) 0)
                          (- (length coloured) (length name)))))
      (if (eq (getf label :align) :right)
          (progn
            (setf output (concatenate 'string output (%pad coloured pad-length :start)
                                      space prefix space))
            (incf indent (+ (or (getf label :width) 0) (length space))))
          (setf output (concatenate 'string output prefix space
                                    (%pad coloured pad-length :end) space))))
    (setf output (concatenate 'string output
                              (%indent-continuations
                               (cordis:format-log exporter message) indent)))
    (when (and show-diff previous-timestamp)
      (setf output (concatenate 'string
                                output
                                (cordis:logger-color
                                 exporter (cordis:logger-code (cordis:message-name message)
                                                              (cordis:exporter-colors exporter))
                                 (concatenate 'string " +"
                                              (cosmokit:time-format
                                               (- (cordis:message-ts message)
                                                  previous-timestamp)))))))
    output))

;;; ---------------------------------------------------------------------------
;;; The exporter
;;; ---------------------------------------------------------------------------

(defun make-console-exporter (ctx &optional config)
  "Register a console exporter on CTX's logging service and return it.

CONFIG is a plist: `:COLORS` (NIL or a palette level), `:MAX-LENGTH`, `:LEVELS`,
`:SHOW-DIFF`, `:SHOW-TIME`, and `:LABEL` with `:WIDTH`, `:MARGIN` and `:ALIGN`.
The exporter is owned by CTX's fiber, so it is removed when that fiber unloads.

Colours are off unless asked for, where the original's Node build detects a
terminal.  An absent `:SHOW-TIME` and an explicit NIL are the same thing in a
plist, so either takes the default; `:SHOW-TIME` with an empty string is how a
caller asks for a line with no timestamp.  `:SHOW-DIFF` measures each message
against the one before it, and against the moment the exporter was built until
the first one arrives."
  (let* ((show-time (or (getf config :show-time) +default-show-time+))
         (show-diff (getf config :show-diff))
         (label (getf config :label))
         (timestamp (cosmokit:now-milliseconds))
         (exporter (cordis:make-exporter :colors (getf config :colors)
                                         :max-length (getf config :max-length)
                                         :levels (getf config :levels))))
    ;; The export function is set once the structure exists, because rendering
    ;; reads the exporter it belongs to: FORMAT-LOG takes its max length and
    ;; LOGGER-COLOR its colours.  Binding the name to NIL first and assigning into
    ;; it would leave an initial value nothing can read.
    (setf (cordis:exporter-export-fn exporter)
          (lambda (message)
            ;; The stream is resolved per message, so a caller can redirect a
            ;; line by rebinding *STANDARD-OUTPUT*.
            (let ((stream *standard-output*))
              (write-string (%render exporter message show-time show-diff
                                     label timestamp)
                            stream)
              (terpri stream))
            (setf timestamp (cordis:message-ts message))))
    (cordis:logger-service-add-exporter ctx exporter)
    exporter))

;; The name a configuration row writes, and the original's `ConsoleExporter.name`.
;; The activation answers NIL rather than the exporter, because a plugin's return
;; value is read as a plugin to load.
(cordis:defplugin-class logger-console () ())

(defmethod cordis:activate ((plugin logger-console) scope)
  "Install the console exporter while the owning fiber is alive."
  (declare (ignore scope))
  (make-console-exporter (cordis:lifecycle-plugin-ctx plugin)
                         (cordis:lifecycle-plugin-config plugin))
  nil)
