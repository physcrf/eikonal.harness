;;;; typed-stream.lisp --- the typed streaming chunk and its reader
;;;;
;;;; Slice 3's streaming half (docs/messages-slice-plan.md): one model stream's
;;;; chunks are objects with a subclass per member of the seven-tag vocabulary.
;;;; Provider adapters keep producing the plists they already produce; the
;;;; assembler decodes one at the entry, and the accessors answer either shape.
;;;; The wire side is the source plist: ENCODE-STREAM-CHUNK returns it unchanged,
;;;; which is all a durable re-read needs.

(in-package #:eikonal.harness.native.llm)

;;; ---------------------------------------------------------------------------
;;; The classes
;;; ---------------------------------------------------------------------------

(defclass stream-chunk ()
  ((type :initarg :type :reader %chunk-type)
   (index :initarg :index :initform nil :reader %chunk-index)
   (raw :initarg :raw :initform nil :reader stream-chunk-raw))
  (:documentation
   "One streaming member read into an object.

TYPE and INDEX are on every member; RAW is the plist this object was read from.
A chunk constructed from scratch is not supported yet -- the provider adapters
still build the wire plist -- so ENCODE-STREAM-CHUNK answers RAW."))

(defclass raw-stream-chunk (stream-chunk) ()
  (:documentation "A chunk whose tag this build does not know."))

(defclass block-start-chunk (stream-chunk)
  ((block-type :initarg :block-type :initform nil :reader %chunk-block-type)))

(defclass text-delta-chunk (stream-chunk)
  ((text :initarg :text :initform nil :reader %chunk-text)))

(defclass reasoning-delta-chunk (stream-chunk)
  ((text :initarg :text :initform nil :reader %chunk-text)))

(defclass tool-call-delta-chunk (stream-chunk)
  ((id :initarg :id :initform nil :reader %chunk-id)
   (name :initarg :name :initform nil :reader %chunk-name)
   (arguments-delta :initarg :arguments-delta :initform nil
                    :reader %chunk-arguments-delta)))

(defclass block-end-chunk (stream-chunk)
  ((block :initarg :block :initform nil :reader %chunk-block)))

(defclass usage-chunk (stream-chunk)
  ((usage :initarg :usage :initform nil :reader %chunk-usage)))

(defclass finish-chunk (stream-chunk)
  ((reason :initarg :reason :initform nil :reader %chunk-reason)
   (replay-state :initarg :replay-state :initform nil
                 :reader %chunk-replay-state)))

;;; ---------------------------------------------------------------------------
;;; Accessors, object side
;;; ---------------------------------------------------------------------------

(defmethod stream-chunk-type ((chunk stream-chunk))
  (%chunk-type chunk))

(defmethod stream-chunk-index ((chunk stream-chunk))
  (%chunk-index chunk))

(defmethod stream-chunk-block-type ((chunk stream-chunk)) nil)
(defmethod stream-chunk-block-type ((chunk block-start-chunk))
  (%chunk-block-type chunk))

(defmethod stream-chunk-text ((chunk stream-chunk)) nil)
(defmethod stream-chunk-text ((chunk text-delta-chunk))
  (%chunk-text chunk))
(defmethod stream-chunk-text ((chunk reasoning-delta-chunk))
  (%chunk-text chunk))

(defmethod stream-chunk-id ((chunk stream-chunk)) nil)
(defmethod stream-chunk-id ((chunk tool-call-delta-chunk))
  (%chunk-id chunk))

(defmethod stream-chunk-name ((chunk stream-chunk)) nil)
(defmethod stream-chunk-name ((chunk tool-call-delta-chunk))
  (%chunk-name chunk))

(defmethod stream-chunk-arguments-delta ((chunk stream-chunk)) nil)
(defmethod stream-chunk-arguments-delta ((chunk tool-call-delta-chunk))
  (%chunk-arguments-delta chunk))

(defmethod stream-chunk-block ((chunk stream-chunk)) nil)
(defmethod stream-chunk-block ((chunk block-end-chunk))
  (%chunk-block chunk))

(defmethod stream-chunk-usage ((chunk stream-chunk)) nil)
(defmethod stream-chunk-usage ((chunk usage-chunk))
  (%chunk-usage chunk))

(defmethod stream-chunk-reason ((chunk stream-chunk)) nil)
(defmethod stream-chunk-reason ((chunk finish-chunk))
  (%chunk-reason chunk))

(defmethod stream-chunk-replay-state ((chunk stream-chunk)) nil)
(defmethod stream-chunk-replay-state ((chunk finish-chunk))
  (%chunk-replay-state chunk))

;;; ---------------------------------------------------------------------------
;;; The codec
;;; ---------------------------------------------------------------------------

(defun %chunk-field (plist key)
  "PLIST's value for KEY, the keyword-keyed member a chunk uses.

The walk is over pairs, not MEMBER: a chunk's own value can equal a key --
`(:type :usage :usage …)' is the case that made this a function."
  (loop for (candidate value) on plist by #'cddr
        when (eq candidate key) return value))

(defun decode-stream-chunk (plist)
  "Read the wire PLIST into the chunk object its `:type' names.

An unknown tag answers a RAW-STREAM-CHUNK holding PLIST, which is how a plugin's
own streaming member survives."
  (if (typep plist 'stream-chunk)
      plist
      (let ((type (%chunk-field plist :type))
            (index (%chunk-field plist :index)))
        (case type
          (:block-start
           (make-instance 'block-start-chunk
                          :type type :index index
                          :block-type (%chunk-field plist :block-type)
                          :raw plist))
          (:text-delta
           (make-instance 'text-delta-chunk
                          :type type :index index
                          :text (%chunk-field plist :text) :raw plist))
          (:reasoning-delta
           (make-instance 'reasoning-delta-chunk
                          :type type :index index
                          :text (%chunk-field plist :text) :raw plist))
          (:tool-call-delta
           (make-instance 'tool-call-delta-chunk
                          :type type :index index
                          :id (%chunk-field plist :id)
                          :name (%chunk-field plist :name)
                          :arguments-delta (%chunk-field plist :arguments-delta)
                          :raw plist))
          (:block-end
           (make-instance 'block-end-chunk
                          :type type :index index
                          :block (%chunk-field plist :block) :raw plist))
          (:usage
           (make-instance 'usage-chunk
                          :type type :index index
                          :usage (%chunk-field plist :usage) :raw plist))
          (:finish
           (make-instance 'finish-chunk
                          :type type :index index
                          :reason (%chunk-field plist :reason)
                          :replay-state (%chunk-field plist :replay-state)
                          :raw plist))
          (t (make-instance 'raw-stream-chunk
                            :type type :index index :raw plist))))))

(defgeneric encode-stream-chunk (chunk)
  (:documentation
   "Answer CHUNK as the wire plist a stream log carries.

A decoded chunk answers its source unchanged; constructing one from scratch is
not supported while the provider adapters still build the wire shape."))

(defmethod encode-stream-chunk ((chunk stream-chunk))
  (stream-chunk-raw chunk))
