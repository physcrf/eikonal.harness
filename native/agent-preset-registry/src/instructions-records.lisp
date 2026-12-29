;;;; records.lisp --- the records the instruction state keeps internally
;;;;
;;;; The upstream port reads and writes plain objects: an instruction file, an
;;;; instruction change, a version cache entry, a cache transition, and the
;;;; baseline's two maps.  Here each record is a class, and the wire shapes stay
;;;; plists at the message and rendering boundaries.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Records are classes, wire shapes are plists
;;;;     `InstructionFile', `LoadedInstructionFile', and `InstructionTruncation'
;;;;     are classes; `InstructionRenderItem' and `InstructionBaselineSet' too,
;;;;     while a render result still carries the plist envelope.
;;;;     `InstructionChange' is a class; a message source still carries
;;;;     `(:ACTION … :SCOPE … :PATH … [:DIGEST …])' plists, encoded and decoded at
;;;;     that boundary.  `InstructionVersionState', `InstructionVersionUpdate',
;;;;     and `InstructionBaselineState' are classes throughout.

(in-package #:eikonal.harness.native.agent-instructions)

;;; ---------------------------------------------------------------------------
;;; Instruction files
;;; ---------------------------------------------------------------------------

(defclass instruction-file ()
  ((absolute-path :initarg :absolute-path :initform nil
                  :reader instruction-file-absolute-path)
   (display-path :initarg :display-path :initform nil
                 :reader instruction-file-display-path)
   (target :initarg :target :initform nil :reader instruction-file-target)
   (version :initarg :version :initform nil :reader instruction-file-version)
   (size :initarg :size :initform nil :reader instruction-file-size)
   (chain :initarg :chain :initform nil :reader instruction-file-chain))
  (:documentation
   "A discovered or probed instruction candidate.

TARGET is the provider-resolved path, VERSION its metadata version, and SIZE its
byte length when the probe reported one.  CHAIN groups files into one render
budget; discovered files carry it, a bare render input need not."))

(defun make-instruction-file (&key absolute-path display-path target version size chain)
  "Build one discovered or probed instruction candidate."
  (make-instance 'instruction-file
                 :absolute-path absolute-path
                 :display-path display-path
                 :target target
                 :version version
                 :size size
                 :chain chain))

(defclass loaded-instruction-file (instruction-file)
  ((content :initarg :content :initform nil
            :reader loaded-instruction-file-content))
  (:documentation
   "An instruction candidate with the text the provider returned for it."))

(defun make-loaded-instruction-file (&key absolute-path display-path content
                                          target version size chain)
  "Build one loaded instruction file."
  (make-instance 'loaded-instruction-file
                 :absolute-path absolute-path
                 :display-path display-path
                 :content content
                 :target target
                 :version version
                 :size size
                 :chain chain))

(defclass instruction-truncation ()
  ((display-path :initarg :display-path :initform nil
                 :reader instruction-truncation-display-path)
   (original-bytes :initarg :original-bytes :initform nil
                   :reader instruction-truncation-original-bytes)
   (included-bytes :initarg :included-bytes :initform nil
                   :reader instruction-truncation-included-bytes))
  (:documentation
   "How much of one file's text the renderer kept after truncation."))

(defun make-instruction-truncation (&key display-path original-bytes included-bytes)
  "Build one truncation record."
  (make-instance 'instruction-truncation
                 :display-path display-path
                 :original-bytes original-bytes
                 :included-bytes included-bytes))

(defclass instruction-render-item ()
  ((change :initarg :change :initform nil :reader instruction-render-item-change)
   (file :initarg :file :initform nil :reader instruction-render-item-file))
  (:documentation
   "One reconciliation render item: CHANGE with the loaded FILE it applies to."))

(defun make-instruction-render-item (&key change file)
  "Build one reconciliation render item."
  (make-instance 'instruction-render-item :change change :file file))

(defclass instruction-baseline-set ()
  ((rendered :initarg :rendered :initform nil
             :reader instruction-baseline-set-rendered)
   (observed :initarg :observed :initform nil
             :reader instruction-baseline-set-observed)
   (included :initarg :included :initform nil
             :reader instruction-baseline-set-included))
  (:documentation
   "A loaded baseline: its rendered envelope, observed files, and included files."))

(defun make-instruction-baseline-set (&key rendered observed included)
  "Build one loaded baseline set."
  (make-instance 'instruction-baseline-set
                 :rendered rendered :observed observed :included included))

;;; ---------------------------------------------------------------------------
;;; Instruction changes
;;; ---------------------------------------------------------------------------

(defclass instruction-change ()
  ((action :initarg :action :initform nil :reader instruction-change-action)
   (scope :initarg :scope :initform nil :reader instruction-change-scope)
   (path :initarg :path :initform nil :reader instruction-change-path)
   (digest :initarg :digest :initform nil :reader instruction-change-digest))
  (:documentation
   "One instruction transition the session records.

DIGEST is NIL for a removal or for a source that did not carry one."))

(defun make-instruction-change (&key action scope path digest)
  "Build one instruction transition."
  (make-instance 'instruction-change
                 :action action :scope scope :path path :digest digest))

(defun instruction-change-plist (change)
  "CHANGE as the wire plist a message source carries."
  (list* :action (instruction-change-action change)
         :scope (instruction-change-scope change)
         :path (instruction-change-path change)
         (when (instruction-change-digest change)
           (list :digest (instruction-change-digest change)))))

(defun %action-keyword (value)
  "VALUE as one of :SET, :REPLACE, or :REMOVE, or NIL when it is none."
  (cond ((eq value :set) :set)
        ((eq value :replace) :replace)
        ((eq value :remove) :remove)
        ((and (stringp value)
              (string-equal value "set")) :set)
        ((and (stringp value)
              (string-equal value "replace")) :replace)
        ((and (stringp value)
              (string-equal value "remove")) :remove)
        (t nil)))

(defun %as-instruction-change (value)
  "VALUE as an INSTRUCTION-CHANGE, decoding a wire plist when it is not one."
  (if (typep value 'instruction-change)
      value
      (let ((action (%action-keyword (getf value :action))))
        (unless action
          (error "Not an instruction change: ~s" value))
        (make-instruction-change
         :action action
         :scope (getf value :scope)
         :path (getf value :path)
         :digest (getf value :digest)))))

;;; ---------------------------------------------------------------------------
;;; Version cache and baseline state
;;; ---------------------------------------------------------------------------

(defclass instruction-version-state ()
  ((path :initarg :path :initform nil :reader instruction-version-state-path)
   (version :initarg :version :initform nil :reader instruction-version-state-version)
   (digest :initarg :digest :initform nil :reader instruction-version-state-digest)
   (trimmed-digest :initarg :trimmed-digest :initform nil
                   :reader instruction-version-state-trimmed-digest))
  (:documentation
   "The metadata cache entry for one instruction scope."))

(defun make-instruction-version-state (&key path version digest trimmed-digest)
  "Build one instruction version-state entry."
  (make-instance 'instruction-version-state
                 :path path :version version :digest digest
                 :trimmed-digest trimmed-digest))

(defclass instruction-version-update ()
  ((change :initarg :change :initform nil :reader instruction-version-update-change)
   (state :initarg :state :initform nil :reader instruction-version-update-state))
  (:documentation
   "One metadata-cache transition: CHANGE's scope takes STATE, or loses it when
STATE is NIL."))

(defun make-instruction-version-update (&key change state)
  "Build one instruction version-cache transition."
  (make-instance 'instruction-version-update :change change :state state))

(defclass instruction-baseline-state ()
  ((changes :initarg :changes :initform nil
            :reader instruction-baseline-state-changes)
   (changes-order :initarg :changes-order :initform nil
                  :reader instruction-baseline-state-changes-order)
   (versions :initarg :versions :initform nil
             :reader instruction-baseline-state-versions)
   (versions-order :initarg :versions-order :initform nil
                   :reader instruction-baseline-state-versions-order))
  (:documentation
   "The change map, version map, and insertion orders retained per baseline."))

(defun make-instruction-baseline-state (&key changes changes-order
                                             versions versions-order)
  "Build one baseline instruction state."
  (make-instance 'instruction-baseline-state
                 :changes changes
                 :changes-order changes-order
                 :versions versions
                 :versions-order versions-order))
