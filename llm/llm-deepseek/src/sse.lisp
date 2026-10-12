;;;; sse.lisp --- Server-Sent Events framing
;;;;
;;;; The original delegates this to `eventsource-parser`, a third-party package
;;;; that turns a byte stream into event objects.  This port has no such
;;;; dependency and no byte stream to feed it: the transport answers a decoded
;;;; response body, so framing is a walk over a string and nothing else.  It
;;;; lives here rather than in a system of its own because its only two callers
;;;; are the two protocols below, which is the same reason DSH.SPILL keeps its
;;;; locator.
;;;;
;;;;   frame   (:event "message_start" :data "{…}")
;;;;
;;;; The `id` and `retry` fields are parsed by the original and used by nothing
;;;; in it, so they are not kept; a host transport that needs them can read the
;;;; same text.
;;;;
;;;; Four rules are the specification's, and each one matters to a caller:
;;;;
;;;;   A line ends at CR, LF, or CRLF
;;;;     The three forms are accepted, so a gateway that writes bare CR does not
;;;;     merge two events into one.
;;;;
;;;;   A comment is ignored
;;;;     A line whose first character is a colon carries transport activity and
;;;;     no payload, which is why the original routes comments to its idle
;;;;     watchdog rather than to the reader.
;;;;
;;;;   Only a blank line dispatches
;;;;     An event is complete at its terminator and not before, so a tail that
;;;;     ends without one is truncation rather than a payload.  This is what
;;;;     makes the caller's `[DONE]` check meaningful: a provider that dies
;;;;     mid-event leaves the last frame undelivered.
;;;;
;;;;   Empty data does not dispatch
;;;;     A lone `data:' line is discarded here.  That is a deliberate tightening,
;;;;     not what the EVENTSOURCE specification says: `eventsource-parser' dispatches
;;;;     a frame once it has seen any `data:' field, empty included, and WHATWG
;;;;     EventSource does the same.  The tightening keeps a keep-alive
;;;;     comment-shaped frame from reaching the reader as an empty JSON document.
;;;;
;;;; One character is handled rather than ignored.  A response may open with a
;;;; byte-order mark; `TextDecoderStream` strips it upstream, so the framer
;;;; strips it here, which is the one place the decoding that used to precede
;;;; this walk still leaves a trace.

(in-package #:dsh.llm.llm-deepseek)

(defconstant +byte-order-mark+ #xfeff
  "The code point a UTF-8 byte-order mark decodes to.")

(defun sse-frame-event (frame)
  "The event name FRAME carries, or NIL when it carries none.

The original reads `frame.event`; a frame with no `event:` field has an empty
event type, which is what a caller compares against the type inside its JSON
payload."
  (getf frame :event))

(defun sse-frame-data (frame)
  "The payload text FRAME carries.

Multiple `data:` fields are joined with newlines, which is what the
specification requires and what a provider that wraps a long JSON document
relies on."
  (getf frame :data))

(defun %sse-line-end (text position)
  "Return two values: where the line starting at POSITION ends, and where the
next one starts, or NIL when TEXT holds no line terminator after POSITION.

CRLF counts once, so a Windows-style gateway does not produce an empty line
between every pair of real ones.  The exit is a RETURN-FROM rather than a LOOP
RETURN, because a loop's value is discarded and both answers are needed."
  (block found
    (let ((length (length text)))
      (loop for index from position below length
            do (let ((character (char text index)))
                 (cond ((char= character #\Newline)
                        (return-from found (values index (1+ index))))
                       ((char= character #\Return)
                        (return-from found
                          (values index
                                  (if (and (< (1+ index) length)
                                           (char= (char text (1+ index)) #\Newline))
                                      (+ index 2)
                                      (1+ index)))))))))))

(defun %sse-field (line)
  "Return two values: the field name and value LINE carries.

The name is everything before the first colon and the value everything after it,
with one leading space removed from the value — the specification's rule, which
is why `data:  x` carries one leading space and `data: x` carries none."
  (let ((colon (position #\: line)))
    (if (null colon)
        (values line "")
        (let ((value (subseq line (1+ colon))))
          (values (subseq line 0 colon)
                  (if (and (plusp (length value)) (char= (char value 0) #\Space))
                      (subseq value 1)
                      value))))))

(defun parse-sse-frames (text)
  "The SSE frames TEXT carries, in order, as a vector.

Each frame is a plist carrying :EVENT and :DATA; :EVENT is NIL for a frame whose
provider sent no event name.  A trailing line without a terminator is dropped,
so a truncated response yields the events it completed and nothing more."
  (let ((frames '())
        (event nil)
        (data '())
        (length (length text))
        (position 0))
    (when (and (plusp length) (= (char-code (char text 0)) +byte-order-mark+))
      (setf position 1))
    (loop
      (when (>= position length) (return))
      (multiple-value-bind (line-end next) (%sse-line-end text position)
        ;; An unterminated tail is not an event; see the file header.
        (unless line-end (return))
        (let ((line (subseq text position line-end)))
          (setf position next)
          (cond ((zerop (length line))
                 (let ((payload (format nil "~{~a~^~%~}" (nreverse data))))
                   (when (plusp (length payload))
                     (push (list :event event :data payload) frames)))
                 (setf data '())
                 (setf event nil))
                ((char= (char line 0) #\:) nil)
                (t (multiple-value-bind (field value) (%sse-field line)
                     (cond                             ;; An empty value declares no event name: the parser the
                            ;; original uses normalizes `event:' to `undefined', so a
                            ;; bare field must not fail every frame's type check.
                            ((string= field "event")
                             (setf event (if (plusp (length value)) value nil)))
                           ((string= field "data") (push value data)))))))))
    (coerce (nreverse frames) 'vector)))
