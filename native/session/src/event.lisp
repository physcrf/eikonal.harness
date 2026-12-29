;;;; event.lisp --- typed session events and their wire codec
;;;;
;;;; The first half of slice 2 (docs/events-slice-plan.md): a session event is an
;;;; object with a typed envelope and, for the five core types, typed data slots.
;;;; Session storage still speaks the plist a log on disk carries: DECODE-EVENT
;;;; reads that plist into an object, ENCODE-EVENT answers the plist it was read
;;;; from byte-for-byte, and an unknown type survives as RAW-SESSION-EVENT.  The
;;;; session's own append/replay paths move onto these objects in E1/E2.

(in-package #:eikonal.harness.native.session)

;;; ---------------------------------------------------------------------------
;;; The envelope
;;; ---------------------------------------------------------------------------

(defclass session-event ()
  ((type :initarg :type :reader %event-type)
   (seq :initarg :seq :initform nil :reader %event-seq)
   (time :initarg :time :initform nil :reader %event-time)
   (data :initarg :data :reader %event-data)
   (surface-op :initarg :surface-op :initform nil :reader %event-surface-op)
   (source-event-seqs :initarg :source-event-seqs :initform nil
                      :reader %event-source-event-seqs)
   (ignorable :initarg :ignorable :initform nil :reader %event-ignorable)
   (raw :initarg :raw :initform nil :reader session-event-raw))
  (:documentation
   "One session event read into an object.

TYPE, SEQ, TIME, DATA, and the three optional envelope members are the wire
envelope; RAW is the plist this object was decoded from.  ENCODE-EVENT answers RAW
unchanged while it is present, which is what makes replay byte-identical even when
the log's key order differs from the order this module would build.  A freshly
constructed event has no RAW and is encoded from its slots in declaration order."))

(defclass raw-session-event (session-event)
  ()
  (:documentation
   "An event whose type this build does not know.

The envelope is decoded like any other; the payload stays the original plist, and
ENCODE-EVENT returns the source unchanged, so a newer harness's event survives a
read/write round trip.  The `ignorable' marker still decides whether a reader may
skip it: this class never changes that decision."))

;;; ---------------------------------------------------------------------------
;;; Domain types (P5; see docs/type-conventions.md)
;;; ---------------------------------------------------------------------------
;;; SESSION-EVENT is the typed view and the plist is the wire view; both are one
;;; domain value, so EVENT is the union rather than a synonym for either.  The
;;; accessor generics below read whichever representation they are handed.

(deftype event ()
  "One session event: a typed SESSION-EVENT or the wire plist a log carries."
  '(or session-event list))

(defun session-event-p (value)
  "Whether VALUE is a SESSION-EVENT."
  (typep value 'session-event))

;;; ---------------------------------------------------------------------------
;;; Envelope accessors, object side
;;; ---------------------------------------------------------------------------

(defmethod event-type ((event session-event))
  (%event-type event))

(defmethod event-seq ((event session-event))
  (%event-seq event))

(defmethod event-time ((event session-event))
  (%event-time event))

(defmethod event-data ((event session-event))
  (%event-data event))

(defmethod event-surface-op ((event session-event))
  (%event-surface-op event))

(defmethod event-source-event-seqs ((event session-event))
  (%event-source-event-seqs event))

(defmethod event-ignorable ((event session-event))
  (%event-ignorable event))

;;; ---------------------------------------------------------------------------
;;; The codec
;;; ---------------------------------------------------------------------------

(defgeneric encode-event (event)
  (:documentation
   "Answer EVENT as the wire plist a session log carries.

A decoded event answers its source plist unchanged; a constructed one is built
from the envelope and ENCODE-EVENT-DATA in a stable order."))

(defgeneric encode-event-data (event)
  (:documentation
   "Answer EVENT's payload as a plist.

The default keeps the decoded payload unchanged.  A DEFINE-EVENT subclass states
its own order from its data slots."))

(defmethod encode-event-data ((event session-event))
  (declare (optimize (speed 3) (safety 1))
           (type session-event event))
  (event-data event))

(defmethod encode-event ((event session-event))
  (declare (optimize (speed 3) (safety 1))
           (type session-event event))
  (or (session-event-raw event)
      (append (list :type (%event-type event)
                    :seq (%event-seq event)
                    :time (%event-time event)
                    :data (encode-event-data event))
              (when (%event-surface-op event)
                (list :surface-op (%event-surface-op event)))
              (when (%event-source-event-seqs event)
                (list :source-event-seqs (%event-source-event-seqs event)))
              (when (%event-ignorable event)
                (list :ignorable t)))))

(defmethod encode-event ((event raw-session-event))
  (declare (optimize (speed 3) (safety 1))
           (type raw-session-event event))
  (or (session-event-raw event)
      (call-next-method)))

(defparameter *event-decoders* (make-hash-table :test #'eq)
  "Type keyword to the function DECODE-EVENT calls for it.

DEFINE-EVENT installs one entry per class; a type absent here is decoded as a
RAW-SESSION-EVENT by DECODE-EVENT.")

(defun decode-event (plist)
  "Read the wire PLIST into the object its `:type' names.

An unknown type answers a RAW-SESSION-EVENT holding PLIST, which is the forward
compatibility the `ignorable' marker builds on."
  (declare (optimize (speed 3) (safety 1))
           (type list plist))
  (the session-event
    (let* ((type (nth-value 0 (json-object-field plist :type)))
           (decoder (gethash type *event-decoders*)))
      (if decoder
          (funcall decoder plist)
          (make-instance 'raw-session-event
                         :type type
                         :seq (nth-value 0 (json-object-field plist :seq))
                         :time (nth-value 0 (json-object-field plist :time))
                         :data (nth-value 0 (json-object-field plist :data))
                         :surface-op (nth-value 0 (json-object-field plist :surface-op))
                         :source-event-seqs (nth-value 0 (json-object-field
                                                          plist :source-event-seqs))
                         :ignorable (nth-value 0 (json-object-field plist :ignorable))
                         :raw plist)))))

;;; ---------------------------------------------------------------------------
;;; Handling
;;; ---------------------------------------------------------------------------

(defgeneric handle-event (event handler)
  (:documentation
   "Hand EVENT to HANDLER.

HANDLER is a function of one argument.  The generic is the extension point the
agent loop's listener migrates onto: a later slice can specialize it per event
class without changing the call site."))

(defmethod handle-event ((event session-event) handler)
  (funcall handler event))

;;; ---------------------------------------------------------------------------
;;; The five core event types
;;; ---------------------------------------------------------------------------

(declaim (inline %event-data-field))

(defun %event-data-field (data key)
  "DATA's KEY and whether it is stated, as two values."
  (json-object-field data key))

(defmacro define-event (name &key type parameters)
  "Define one typed session event class, its decoder, and its data encoder.

NAME names the class `<NAME>-EVENT'.  TYPE is the wire `:type' keyword.
PARAMETERS is a list of `(SLOT TYPE &key :required)'; each slot gets a reader
`<NAME>-EVENT-<SLOT>' and a presence reader `<NAME>-EVENT-<SLOT>-PRESENT-P'.
A required slot is always encoded; an optional one only when it was stated."
  (unless (symbolp name)
    (error "DEFINE-EVENT: NAME must be a symbol; got ~s" name))
  (unless (keywordp type)
    (error "DEFINE-EVENT ~s: :TYPE must be a keyword; got ~s" name type))
  (unless (listp parameters)
    (error "DEFINE-EVENT ~s: :PARAMETERS must be a list; got ~s"
           name parameters))
  (dolist (spec parameters)
    (unless (and (consp spec)
                 (consp (cdr spec))
                 (listp (cddr spec))
                 (symbolp (first spec)))
      (error "DEFINE-EVENT ~s: each parameter must be (SLOT TYPE . OPTIONS); got ~s"
             name spec))
    (let ((options (cddr spec)))
      (unless (evenp (length options))
        (error "DEFINE-EVENT ~s: parameter ~s has an odd option list"
               name (first spec)))
      (loop for (key value) on options by #'cddr
            unless (member key '(:required))
              do (error "DEFINE-EVENT ~s: unknown option ~s for parameter ~s"
                        name key (first spec)))))
  (let* ((package *package*)
         (class (intern (format nil "~A-EVENT" (symbol-name name)) package))
         (constructor (intern (format nil "MAKE-~A-EVENT" (symbol-name name))
                              package))
         (slots (mapcar (lambda (spec)
                          (let ((slot (first spec))
                                (options (cddr spec)))
                            (list slot
                                  (intern (format nil "~A-EVENT-~A"
                                                  (symbol-name name)
                                                  (symbol-name slot))
                                          package)
                                  (intern (format nil "~A-EVENT-~A-PRESENT-P"
                                                  (symbol-name name)
                                                  (symbol-name slot))
                                          package)
                                  (and (member :required options) t))))
                        parameters)))
    `(progn
       (defclass ,class (session-event)
         ,(loop for (slot reader presence required) in slots
                append (list (list slot :initarg (intern (string-upcase
                                                          (symbol-name slot))
                                                        "KEYWORD")
                                   :reader reader)
                             (list (intern (format nil "~A-PRESENT-P"
                                                   (symbol-name slot))
                                           package)
                                   :initarg (intern (format nil "~A-PRESENT-P"
                                                            (symbol-name slot))
                                                    "KEYWORD")
                                   :reader presence))))

       ;; The same readers answer a raw event plist, whose payload still has
       ;; keyword members.  That fallback is what lets one call site migrate at
       ;; a time: a decoded event reads the slot, a wire plist reads the member.
       ,@(loop for (slot reader presence required) in slots
               for key = (intern (string-upcase (symbol-name slot)) "KEYWORD")
               append (list
                       `(defmethod ,reader ((event cons))
                          (nth-value 0 (%event-data-field (event-data event)
                                                          ,key)))
                       `(defmethod ,presence ((event cons))
                          (nth-value 1 (%event-data-field (event-data event)
                                                          ,key)))))

       (defmethod encode-event-data ((event ,class))
         (or (append
              ,@(loop for (slot reader presence required) in slots
                  for key = (intern (string-upcase (symbol-name slot)) "KEYWORD")
                  collect (if required
                              `(list ,key (,reader event))
                              `(when (,presence event)
                                 (list ,key (,reader event))))))
             +empty-object+))

       (defun ,constructor
           (&key ,@(loop for (slot reader presence required) in slots
                         collect (if required
                                     slot
                                     (list slot nil
                                           (intern (format nil "~A-P"
                                                           (symbol-name slot))
                                                   package))))
                 (surface-op nil) (source-event-seqs nil) (ignorable nil))
         (make-instance ',class
                        :type ,type
                        :seq nil
                        :time nil
                        :data nil
                        :surface-op surface-op
                        :source-event-seqs source-event-seqs
                        :ignorable ignorable
                        ,@(loop for (slot reader presence required) in slots
                                for keyword = (intern (string-upcase
                                                      (symbol-name slot))
                                                     "KEYWORD")
                                for present-keyword =
                                (intern (format nil "~A-PRESENT-P"
                                                (symbol-name slot))
                                        "KEYWORD")
                                append
                                (if required
                                    (list keyword slot present-keyword t)
                                    (list keyword slot present-keyword
                                          (intern (format nil "~A-P"
                                                          (symbol-name slot))
                                                  package))))))

       (setf (gethash ,type *event-decoders*)
             ;; One pass over the envelope: six JSON-OBJECT-FIELD scans per event
             ;; was the decode hotspot in profile.txt; a duplicate key keeps the
             ;; last value, which no wire producer emits.
             (lambda (plist)
               (let (seq time data surface-op source-event-seqs ignorable)
                 (when (consp plist)
                   (loop for (key item) on plist by #'cddr
                         do (case key
                              (:seq (setf seq item))
                              (:time (setf time item))
                              (:data (setf data item))
                              (:surface-op (setf surface-op item))
                              (:source-event-seqs (setf source-event-seqs item))
                              (:ignorable (setf ignorable item))
                              (otherwise nil))))
                 (make-instance ',class
                                :type ,type
                                :seq seq
                                :time time
                                :data data
                                :surface-op surface-op
                                :source-event-seqs source-event-seqs
                                :ignorable ignorable
                                :raw plist
                                ,@(loop for (slot reader presence required) in slots
                                        for key = (intern (string-upcase
                                                           (symbol-name slot))
                                                          "KEYWORD")
                                        append
                                        (list (intern (string-upcase
                                                       (symbol-name slot))
                                                      "KEYWORD")
                                              `(nth-value 0
                                                          (%event-data-field data ,key))
                                              (intern (format nil "~A-PRESENT-P"
                                                              (symbol-name slot))
                                                      "KEYWORD")
                                              `(nth-value 1
                                                          (%event-data-field data ,key)))))))))))

(define-event turn-start :type :turn/start
  :parameters ((turn integer :required t)))

(define-event turn-end :type :turn/end
  :parameters ((turn integer :required t)
               (reason t :required t)))

(define-event step-start :type :step/start
  :parameters ((turn integer :required t)
               (step integer :required t)))

(define-event step-end :type :step/end
  :parameters ((turn integer :required t)
               (step integer :required t)))

(define-event session-end-seed :type :session/end-seed
  :parameters ((inherited boolean)))

(define-event recovery-decision :type :turn/recovery
  :parameters ((turn integer)
               (kind string :required t)
               (decision string :required t)
               (attempt integer)
               (detail string)))

;;; ---------------------------------------------------------------------------
;;; Message-bearing events (the typed view starts with the user turn)
;;; ---------------------------------------------------------------------------

(defclass user-message-event (session-event)
  ((message :initarg :message :reader user-message-event-message))
  (:documentation
   "A `:user/message' event whose payload is the typed message.

The envelope's DATA slot still holds the wire message, so every wire-shape
reader (and the durable log) sees exactly what it saw before; the MESSAGE slot is
the typed view.  A decoded event keeps the source plist, so ENCODE-EVENT answers it
unchanged."))

(defmethod user-message-event-message ((event cons))
  "The typed message a raw `:user/message' event carries."
  (decode-message (event-data event)))

(defmethod encode-event-data ((event user-message-event))
  (encode-message (user-message-event-message event)))

(defun make-user-message-event (message &key surface-op source-event-seqs)
  "Build one USER-MESSAGE-EVENT over MESSAGE, a typed object or a wire plist.

SURFACE-OP is required when the event enters the ordered surface; the caller
states it, because only the session knows which node the event appends to."
  (let ((typed (decode-message message)))
    (make-instance 'user-message-event
                   :type :user/message
                   :seq nil
                   :time nil
                   :data (encode-message typed)
                   :surface-op surface-op
                   :source-event-seqs source-event-seqs
                   :message typed)))

(setf (gethash :user/message *event-decoders*)
      (lambda (plist)
        (let* ((data (nth-value 0 (%event-data-field plist :data)))
               (message (decode-message data)))
          (make-instance 'user-message-event
                         :type :user/message
                         :seq (nth-value 0 (%event-data-field plist :seq))
                         :time (nth-value 0 (%event-data-field plist :time))
                         :data data
                         :surface-op (nth-value 0 (%event-data-field plist :surface-op))
                         :source-event-seqs (nth-value 0
                                                       (%event-data-field
                                                        plist :source-event-seqs))
                         :ignorable (nth-value 0 (%event-data-field plist :ignorable))
                         :raw plist
                         :message message))))

;;; ---------------------------------------------------------------------------
;;; The message protocol
;;; ---------------------------------------------------------------------------
;;; Two classes answer "the message this event carries" through different
;;; accessors, and a raw wire plist answers it through neither.  One generic
;;; lets a reader that walks arbitrary events ask the question without first
;;; knowing the class.

(defgeneric event-message (event)
  (:documentation
   "The typed MESSAGE EVENT carries, or NIL when it carries none.

A USER-MESSAGE-EVENT's data is the message itself; a MESSAGE-ENVELOPE-EVENT
wraps it beside turn metadata.  A raw wire plist answers the same decoded
message, so a caller may ask before its own boundary decodes."))

(defmethod event-message ((event session-event))
  nil)

;;; ---------------------------------------------------------------------------
;;; The remaining message-bearing events
;;; ---------------------------------------------------------------------------

(defclass message-envelope-event (session-event)
  ((message :initarg :message :reader message-event-message)
   (turn :initarg :turn :initform nil :reader message-event-turn)
   (step :initarg :step :initform nil :reader message-event-step)
   (stream :initarg :stream :initform nil :reader message-event-stream))
  (:documentation
   "A message-bearing event whose DATA wraps the message beside turn metadata.

The DATA slot keeps the wire plist (message included), so ENCODE-EVENT answers a
decoded event unchanged and every wire-shape reader still sees it; the MESSAGE,
TURN, STEP, and STREAM slots are typed views of the same payload.
USER-MESSAGE-EVENT is separate because its data is the message itself, not an
envelope around it."))

(defmethod message-event-message ((event cons))
  "The typed message a raw message-envelope event carries."
  (decode-message (nth-value 0 (%event-data-field (event-data event) :message))))

(defmethod message-event-turn ((event cons))
  (nth-value 0 (%event-data-field (event-data event) :turn)))

(defmethod message-event-step ((event cons))
  (nth-value 0 (%event-data-field (event-data event) :step)))

(defmethod message-event-stream ((event cons))
  (nth-value 0 (%event-data-field (event-data event) :stream)))

(defclass system-message-event (message-envelope-event) ())
(defclass assistant-message-event (message-envelope-event) ())
(defclass tool-result-event (message-envelope-event) ())

(defmethod event-message ((event user-message-event))
  (user-message-event-message event))

(defmethod event-message ((event message-envelope-event))
  (message-event-message event))

(defmethod event-message ((event cons))
  "The message a raw wire event carries, decoded on demand."
  (case (event-type event)
    (:user/message (user-message-event-message event))
    ((:system/message :assistant/message :tool/result)
     (message-event-message event))
    (t nil)))

(defun %with-encoded-message (data message)
  "DATA with its `:message' entry replaced by MESSAGE's wire plist.

The pair walk leaves every other member, and its order, alone; a reconstructed
message still answers its source plist."
  (loop for (key value) on data by #'cddr
        append (list key (if (eq key :message)
                             (encode-message message)
                             value))))

(defmethod encode-event-data ((event message-envelope-event))
  (%with-encoded-message (event-data event) (message-event-message event)))

(defun %make-message-envelope-event (class type data plist)
  "Build CLASS from the wire envelope PLIST and its DATA."
  (make-instance class
                 :type type
                 :seq (nth-value 0 (%event-data-field plist :seq))
                 :time (nth-value 0 (%event-data-field plist :time))
                 :data data
                 :surface-op (nth-value 0 (%event-data-field plist :surface-op))
                 :source-event-seqs (nth-value 0 (%event-data-field
                                                  plist :source-event-seqs))
                 :ignorable (nth-value 0 (%event-data-field plist :ignorable))
                 :raw plist
                 :message (decode-message
                           (nth-value 0 (%event-data-field data :message)))
                 :turn (nth-value 0 (%event-data-field data :turn))
                 :step (nth-value 0 (%event-data-field data :step))
                 :stream (nth-value 0 (%event-data-field data :stream))))

(defun make-message-envelope-event (class type data
                                   &key surface-op source-event-seqs)
  "Build one message-envelope event of CLASS and TYPE over the wire DATA plist.

DATA states the turn/step members and the message; the message is decoded once
into the typed slot and re-encoded on the way out."
  (make-instance class
                 :type type
                 :seq nil
                 :time nil
                 :data data
                 :surface-op surface-op
                 :source-event-seqs source-event-seqs
                 :message (decode-message (nth-value 0
                                                     (%event-data-field data :message)))
                 :turn (nth-value 0 (%event-data-field data :turn))
                 :step (nth-value 0 (%event-data-field data :step))
                 :stream (nth-value 0 (%event-data-field data :stream))))

(dolist (spec '((:system/message system-message-event)
                (:assistant/message assistant-message-event)
                (:tool/result tool-result-event)))
  (destructuring-bind (type class) spec
    (setf (gethash type *event-decoders*)
          (let ((type type) (class class))
            (lambda (plist)
              (%make-message-envelope-event class type
                                            (nth-value 0
                                                       (%event-data-field plist :data))
                                            plist))))))

(define-event tool-call :type :tool/call
  :parameters ((turn integer :required t)
               (step integer :required t)
               (call-id string :required t)
               (name string :required t)
               (arguments string :required t)))

;;; ---------------------------------------------------------------------------
;;; The remaining payload views
;;; ---------------------------------------------------------------------------
;;; One or two projections read each of these types.  A slot is the member those
;;; readers use; a decoded event still answers its source plist through
;;; ENCODE-EVENT, so declaring a subset changes no wire byte.  Every slot is
;;; optional: the projections treat an absent member as NIL, and no producer in
;;; this tree constructs these event objects.

(define-event agent-preset-selected :type :agent-preset/selected
  :parameters ((agent-preset t)))

(define-event session-title :type :session/title
  :parameters ((title string)
               (message-seqs t)
               (source t)))

(define-event working-directory-change :type :working-directory/change
  :parameters ((cwd string)))

(define-event delivery-accepted :type :session-log-deepseek/delivery-accepted
  :parameters ((session-id string)
               (session-format-version integer)
               (through-seq integer)))

(define-event inbox-spliced :type :agent/inbox/spliced
  :parameters ((target t)
               (start integer)
               (removed-count integer)
               (inserted t)
               (outcome t)))

(define-event request-header :type :request/header
  :parameters ((header t)
               (reason t)))

(define-event approval-policy :type :approval/policy
  :parameters ((policy t)))

(define-event sandbox-mode :type :sandbox/mode
  :parameters ((mode t)))

(define-event todo-write :type :todo/write
  :parameters ((todos t)))

(define-event model-selection-policy :type :subagent/model-selection-policy
  :parameters ((allowed-models t)))

(defun %tree-has-message-p (value)
  "Whether a MESSAGE object occurs anywhere in VALUE's plist/vector tree.

Cycle-safe, and strings are skipped before the vector branch for the reason the
walker below states.

The visited set starts as a list and only becomes a hash table after 64 distinct
containers.  A session append asks this question of every payload, and a typical
payload holds a handful of containers, so allocating a hash table up front made
the common case pay the uncommon case's cost.  The answer is unchanged: the list
and the table hold the same objects, and both are only consulted to break a
cycle."
  (let ((seen '())
        (seen-count 0)
        (seen-table nil))
    (labels ((known-p (object)
               (if seen-table
                   (gethash object seen-table)
                   (member object seen :test #'eq)))
             (remember (object)
               (cond
                 (seen-table
                  (setf (gethash object seen-table) t))
                 ((>= seen-count 64)
                  (let ((table (make-hash-table :test #'eq)))
                    (dolist (item seen) (setf (gethash item table) t))
                    (setf (gethash object table) t)
                    (setf seen-table table)))
                 (t
                  (push object seen)
                  (incf seen-count))))
             (scan (value)
               (cond
                 ((message-p value) t)
                 ((stringp value) nil)
                 ((or (consp value) (vectorp value))
                  (unless (known-p value)
                    (remember value)
                    (if (vectorp value)
                        (some #'scan value)
                        (loop for (key item) on value by #'cddr
                              thereis (or (scan key) (scan item))))))
                 (t nil))))
      (scan value))))

(defun %wire-event-data (value)
  "VALUE with any MESSAGE object anywhere in a plist/vector replaced by its wire form.

Event data is a JSON-shaped plist; a producer may now put typed messages in it
(a notice, a title request, an inbox splice), so the append boundary converts them
exactly once, before the lossless snapshot.  A tree with no message keeps its
identity, which is what lets an adopted seed preserve the event object a caller
handed in."
  (unless (%tree-has-message-p value)
    (return-from %wire-event-data value))
  (let ((seen (make-hash-table :test #'eq)))
    (labels ((walk (value)
               (cond
                 ((message-p value) (encode-message value))
                 ((stringp value) value)
                 ((or (consp value) (vectorp value))
                  ;; The walk is cycle-safe: a test appends a plist that holds
                  ;; itself to prove the lossless snapshot refuses it, and the
                  ;; walker must reach that refusal instead of exhausting the
                  ;; stack first.
                  (if (gethash value seen)
                      value
                      (progn
                        (setf (gethash value seen) t)
                        (if (vectorp value)
                            (map 'vector #'walk value)
                            (loop for (key item) on value by #'cddr
                                  append (list key (walk item)))))))
                 (t value))))
      (walk value))))

;;; ---------------------------------------------------------------------------
;;; Inspection
;;; ---------------------------------------------------------------------------
;;; An event is what a REPL user sees when a log is replayed, and the default
;;; printer showed only `#<TURN-START-EVENT {id}>'.  These two methods name the
;;; envelope and the decoded state, and keep the payload out: one assistant
;;; event can carry a whole message plus a stream of chunks.

(defmethod print-object ((event session-event) stream)
  "Print EVENT as its type, sequence, and whether a log decoded it."
  (print-unreadable-object (event stream :type t :identity t)
    (format stream "~(~a~)~@[ seq=~a~]~@[ time=~a~] ~:[constructed~;decoded~]"
            (%event-type event)
            (%event-seq event)
            (%event-time event)
            (not (null (session-event-raw event))))))

(defmethod describe-object ((event session-event) stream)
  "Describe EVENT's envelope, payload shape, and typed message when it has one."
  (format stream "~&~a~%  type: ~(~a~)~%  seq: ~a~%  time: ~a~%"
          event (%event-type event) (%event-seq event) (%event-time event))
  (format stream "  source: ~:[constructed~;decoded from a wire plist~]~%"
          (not (null (session-event-raw event))))
  (format stream "  surface-op: ~a~%  source-event-seqs: ~a~%  ignorable: ~a~%"
          (or (%event-surface-op event) "(none)")
          (or (%event-source-event-seqs event) "(none)")
          (not (null (%event-ignorable event))))
  (format stream "  data: ~a~%" (type-of (%event-data event)))
  (when (typep event 'user-message-event)
    (format stream "  message: ~a~%" (user-message-event-message event)))
  (when (typep event 'message-envelope-event)
    (format stream "  message: ~a~%  turn: ~a~%  step: ~a~%  stream: ~a~%"
            (message-event-message event)
            (message-event-turn event)
            (message-event-step event)
            (not (null (message-event-stream event))))))

;;; ---------------------------------------------------------------------------
;;; Public API types (P5)
;;; ---------------------------------------------------------------------------
;;; These proclamations follow the DEFGENERIC forms they describe: a later
;;; DEFGENERIC would clobber an earlier FTYPE with its default (FUNCTION (T) *),
;;; which is a style warning and a lost declaration.  DECODE-EVENT states its
;;; values list the way SBCL normalizes a FUNCTION result type, so recompiling
;;; does not report the two spellings as different proclamations.

(declaim
 ;; EVENT's accessors are generic functions with methods over both
 ;; representations; SBCL derives their declared type as (FUNCTION (T) *), and a
 ;; narrower return type is a style warning the warning gate would report.  So the
 ;; public generic accessors carry their method-level (DECLARE (TYPE SESSION-EVENT
 ;; EVENT)) instead, and the plain entry points below carry real FTYPEs.
 (ftype (function (list) (values &optional session-event &rest t)) decode-event))
