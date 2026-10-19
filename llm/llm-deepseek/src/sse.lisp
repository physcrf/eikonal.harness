;;;; sse.lisp --- Server-Sent Events framing
;;;;
;;;; The original delegates this to `eventsource-parser`, a third-party package
;;;; that turns a byte stream into event objects.  This port has no such
;;;; dependency and no byte stream to feed it: the transport answers a decoded
;;;; response body, so framing is a walk over a string and nothing else.  It
;;;; lives here rather than in a system of its own because its only two callers
;;;; are the two protocols below, which is the same reason EIKONAL.HARNESS.SPILL keeps its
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

(in-package #:eikonal.harness.llm.llm-deepseek)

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

;;; ---------------------------------------------------------------------------
;;; The incremental framer
;;; ---------------------------------------------------------------------------
;;;
;;; `PARSE-SSE-FRAMES' below walks a whole body at once, which is what a transport
;;; used to answer.  A transport that streams answers pieces instead, and a piece
;;; can end anywhere — inside a line, inside a CRLF, inside a `data:' field — so
;;; the same rules are kept here as state: text that is not yet a complete line
;;; stays pending, and a frame is dispatched when the blank line that completes it
;;; arrives.  `PARSE-SSE-FRAMES' is this scanner run once over a whole body, so the
;;; two cannot disagree about what a frame is.

(defstruct (sse-scanner (:constructor make-sse-scanner))
  "The state an incremental SSE walk keeps between pieces."
  (pending "")
  (event nil)
  (data '())
  (started nil))

(defun %sse-scanner-dispatch (scanner on-frame)
  "Dispatch the frame SCANNER's accumulated fields complete, when they complete one.

Empty data does not dispatch: the file header's own tightening, which is what
keeps a keep-alive comment-shaped frame from reaching the reader as an empty
document."
  (let ((payload (format nil "~{~a~^~%~}" (nreverse (sse-scanner-data scanner)))))
    (when (plusp (length payload))
      (funcall on-frame (list :event (sse-scanner-event scanner) :data payload))))
  (setf (sse-scanner-data scanner) '()
        (sse-scanner-event scanner) nil))

(defun %sse-scanner-line (scanner line on-frame)
  "Consume one complete LINE of SCANNER's walk."
  (cond ((zerop (length line)) (%sse-scanner-dispatch scanner on-frame))
        ;; A comment carries transport activity and no payload; the original
        ;; routes exactly these to its idle watchdog.
        ((char= (char line 0) #\:) nil)
        (t (multiple-value-bind (field value) (%sse-field line)
             (cond ;; An empty value declares no event name: the parser the
                   ;; original uses normalizes `event:' to `undefined', so a bare
                   ;; field must not fail every frame's type check.
                   ((string= field "event")
                    (setf (sse-scanner-event scanner)
                          (if (plusp (length value)) value nil)))
                   ((string= field "data")
                    (push value (sse-scanner-data scanner))))))))

(defun %sse-scanner-lines (scanner pending complete-p on-frame)
  "Consume every complete line of PENDING, answering the text left over.

A carriage return that ends PENDING is left over unless COMPLETE-P: while more
text may still arrive it can turn out to be half of a CRLF, and consuming it now
would make the line feed that follows look like a second terminator — an empty
line, and a spurious frame.  At the end of the body there is nothing to pair it
with, so it is the bare terminator the walk above accepts."
  (let ((position 0))
    (loop
      (let ((line-end (position-if (lambda (character)
                                     (or (char= character #\Newline)
                                         (char= character #\Return)))
                                   pending :start position)))
        (unless line-end (return))
        (let ((terminator (char pending line-end)))
          (when (and (char= terminator #\Return)
                     (= (1+ line-end) (length pending))
                     (not complete-p))
            (return))
          (%sse-scanner-line scanner (subseq pending position line-end) on-frame)
          (setf position
                (if (and (char= terminator #\Return)
                         (< (1+ line-end) (length pending))
                         (char= (char pending (1+ line-end)) #\Newline))
                    (+ line-end 2)
                    (1+ line-end))))))
    (subseq pending position)))

(defun sse-scanner-write (scanner text on-frame)
  "Consume TEXT, calling ON-FRAME with each frame TEXT completes.

An unterminated tail stays pending: a frame is complete at its blank line and not
before, so a provider that dies mid-frame delivers nothing for it.  A carriage
return at the very end also stays pending until the walk finishes or the next
piece arrives; see SSE-SCANNER-FINISH."
  (when (plusp (length text))
    (setf (sse-scanner-pending scanner)
          (concatenate 'string (sse-scanner-pending scanner) text)))
  (let ((pending (sse-scanner-pending scanner)))
    ;; A byte-order mark is one character by the time text reaches here — the
    ;; transport decodes across pieces — so it cannot arrive split; it is stripped
    ;; once, at the very beginning of the body.
    (unless (sse-scanner-started scanner)
      (when (plusp (length pending))
        (when (= (char-code (char pending 0)) +byte-order-mark+)
          (setf pending (subseq pending 1)))
        (setf (sse-scanner-started scanner) t)))
    (setf (sse-scanner-pending scanner)
          (%sse-scanner-lines scanner pending nil on-frame)))
  (values))

(defun sse-scanner-finish (scanner on-frame)
  "Consume the text the walk held back, as the end of the body.

This is what makes a streamed read agree with a whole-body one: a body that ends
on a bare carriage return dispatches its last frame here, and only the genuinely
unterminated tail of a torn body is still dropped."
  (setf (sse-scanner-pending scanner)
        (%sse-scanner-lines scanner (sse-scanner-pending scanner) t on-frame))
  (values))

(defun parse-sse-frames (text)
  "The SSE frames TEXT carries, in order, as a vector.

Each frame is a plist carrying :EVENT and :DATA; :EVENT is NIL for a frame whose
provider sent no event name.  A trailing line without a terminator is dropped,
so a truncated response yields the events it completed and nothing more.  This is
SSE-SCANNER-WRITE over a whole body; see the section above."
  (let ((frames '())
        (scanner (make-sse-scanner)))
    (flet ((collect (frame) (push frame frames)))
      (sse-scanner-write scanner text #'collect)
      (sse-scanner-finish scanner #'collect))
    (coerce (nreverse frames) 'vector)))
