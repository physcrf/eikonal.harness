;;;; migration.lisp --- append historical child facts after converting V3 to V4
;;;;
;;;; Port of packages/session/session-format-v3-to-v4/src/migration.ts.
;;;;
;;;; One stage converts a released V3 event stream into V4: it renumbers local
;;;; references, rewrites plugin sources, lifts wrapper tool results, namespaces
;;;; content tags, keeps unknown ignorable events opaque, closes an interrupted
;;;; turn when a spliced `next-turn' input was answered by a new turn, and appends
;;;; the catalog facts a parent's historical children contribute.  The header-only
;;;; declaration refuses to create a stage: body restoration requires explicit
;;;; child evidence, including an empty array for a parent with no children.
;;;;
;;;; Differences from the original:
;;;;
;;;;   State is one structure and the stage is the shared protocol structure
;;;;     `ReleasedV3ToV4Stage' is a class here; the state lives in a structure and
;;;;     CREATE-STAGE answers the port's SESSION-FORMAT-MIGRATION-STAGE closures,
;;;;     as the sibling v2-to-v3 migration does.
;;;;   Members are kebab keywords and catalogs are a list
;;;;     `childCreatedAt' is :CHILD-CREATED-AT, and the catalogs a source declared
;;;;     are collected in source order and reversed for the duplicate scan.
;;;;   The mapping is a fill-pointer vector
;;;;     `number[]' grows with every emitted target event; the stage pushes the
;;;;     target position of each source event as it emits.

(in-package #:eikonal.harness.session.session-format-v3-to-v4)

;;; ---------------------------------------------------------------------------
;;; The declaration
;;; ---------------------------------------------------------------------------

(defun migrate-v3-header (header)
  "Bump one validated released-v3 header to v4."
  (assert-released-v3-header header)
  (let ((copy (copy-list header)))
    (setf (getf copy :version) 4)
    copy))

(defparameter session-format-v3-to-v4
  (define-session-format-migration
   (make-session-format-migration
    :name "@deepseek-ai/dsh-session-format-v3-to-v4"
    :from-version 3
    :to-version 4
    :migrate-header #'migrate-v3-header
    :create-stage (lambda (input)
                    (declare (ignore input))
                    (error 'session-format-unsupported-migration-error
                           :message
                           "V3 catalog migration requires explicit historical child facts, including an empty array for a parent without children"))
    :validate-target-header #'assert-released-v4-header))
  "The header-only adjacent migration; see CREATE-SESSION-FORMAT-V3-TO-V4.")

;;; ---------------------------------------------------------------------------
;;; The stage state
;;; ---------------------------------------------------------------------------

(defstruct (v3-to-v4-state (:constructor %make-v3-to-v4-state (input)))
  input
  candidates
  (catalogs '())
  cut
  source-cut
  (mapping (make-array 0 :adjustable t :fill-pointer 0))
  (turn nil)
  (step-open nil)
  (next-turn-spliced nil)
  (next-seq 0)
  (time 0)
  (foreign-delivery-seq nil))

(defun %catalog-candidate-order (left right)
  "Sort two child evidence plists by creation time, then identity."
  (let ((left-time (%field left :child-created-at))
        (right-time (%field right :child-created-at)))
    (cond
      ((< left-time right-time) t)
      ((> left-time right-time) nil)
      (t (string< (%field left :child-id) (%field right :child-id))))))

(defun %state-source-header (state)
  (%field (v3-to-v4-state-input state) :source-header))

(defun make-v3-to-v4-stage (input children)
  "One compiled v3-to-v4 stage carrying CHILDREN as its catalog evidence."
  (assert-released-v3-header (getf input :source-header))
  (let* ((seeded (eq (%field (getf input :source-header) :is-seeded) t))
         (state (%make-v3-to-v4-state input))
         (stage
           (make-session-format-migration-stage
            :header-inherited-event-count (if seeded nil 0)
            :transform-event (lambda (event context)
                               (transform-v3-event state event context))
            :transform-run (lambda (run context)
                             (transform-v3-run state run context))
            :finish (lambda (context) (finish-v3-migration state context)))))
    (setf (v3-to-v4-state-candidates state)
          (stable-sort (mapcar #'child-catalog-source (coerce children 'list))
                       #'%catalog-candidate-order))
    (unless seeded
      (setf (v3-to-v4-state-cut state) 0
            (v3-to-v4-state-source-cut state) 0))
    (setf (v3-to-v4-state-time state) (%field (getf input :source-header) :created-at))
    stage))

;;; ---------------------------------------------------------------------------
;;; One source event
;;; ---------------------------------------------------------------------------

(defun %observe-restart (state event)
  "Return the interrupted turn EVENT closes, updating STATE's turn observation."
  (let* ((type (%field event :type))
         (data (%field event :data))
         (turn (v3-to-v4-state-turn state))
         (interrupted
           (and (eq type :turn/start)
                (not (null turn))
                (not (v3-to-v4-state-step-open state))
                (v3-to-v4-state-next-turn-spliced state)
                (is-session-format-json-object data)
                (eql (%field data :turn) (1+ turn))
                turn)))
    (setf (v3-to-v4-state-next-turn-spliced state)
          (and (eq type :agent/inbox/spliced)
               (is-session-format-json-object data)
               (eq (%field data :target) :next-turn)
               (%array-p (%field data :inserted))
               (plusp (length (%field data :inserted)))))
    (cond
      ((and (eq type :turn/start)
            (is-session-format-json-object data)
            (integerp (%field data :turn)))
       (setf (v3-to-v4-state-turn state) (%field data :turn)))
      ((eq type :turn/end)
       (setf (v3-to-v4-state-turn state) nil))
      ((eq type :step/start)
       (setf (v3-to-v4-state-step-open state) t))
      ((eq type :step/end)
       (setf (v3-to-v4-state-step-open state) nil)))
    interrupted))

(defun %emit-interrupted-turn (state event turn context)
  "Emit the `turn/end' that closes the interrupted TURN before EVENT."
  (emit-event context
              (list :type :turn/end
                    :seq (v3-to-v4-state-next-seq state)
                    :time (%field event :time)
                    :data (list :turn turn :reason (list :kind :interrupted))))
  (incf (v3-to-v4-state-next-seq state)))

(defun %observe-inherited-marker (state event target-seq)
  "Record an inherited marker's target cut, refusing it on an unseeded source."
  (when (and (eq (%field event :type) :session/end-seed)
             (let ((data (%field event :data)))
               (and (is-session-format-json-object data)
                    (eq (%field data :inherited) t))))
    (unless (eq (%field (%state-source-header state) :is-seeded) t)
      (error 'session-format-error
             :message "unseeded format v3 Session contains an inherited end-seed marker"))
    (setf (v3-to-v4-state-source-cut state) (%field event :seq)
          (v3-to-v4-state-cut state) target-seq
          (v3-to-v4-state-catalogs state) '())))

(defun %observe-delivery (state event)
  "Record a foreign current-generation delivery marker, refusing a v4 claim."
  (when (eq (%field event :type) :session-log-deepseek/delivery-accepted)
    (let ((data (%field event :data)))
      (when (and (is-session-format-json-object data)
                 (eql (%field data :session-format-version) 4))
        (error 'session-format-unsupported-migration-error
               :message "format v3 delivery marker claims target format v4")))
    (let ((delivery (validate-delivery-accepted event 3)))
      (when (and delivery
                 (not (equal delivery (%field (%state-source-header state) :id))))
        (setf (v3-to-v4-state-foreign-delivery-seq state) (%field event :seq))))))

(defun %rewrite-message-sources (event)
  "EVENT with each message's plugin source lifted into its producer kind."
  (let ((seq (%field event :seq)))
    (map-event-messages
     event
     (lambda (message)
       (let ((source (%field message :source)))
         (if (not (is-session-format-json-object source))
             message
             (let ((converted (rewrite-v3-message-source source seq
                                                         (%field message :role))))
               (if (eq converted source)
                   message
                   (%with-field message :source converted)))))))))

(defun transform-v3-event (state event context)
  "Convert one released V3 EVENT into the target and emit it through CONTEXT."
  (unless (eql (%field event :seq) (length (v3-to-v4-state-mapping state)))
    (error 'session-format-error :message "V3 source events must be dense"))
  (let ((interrupted (%observe-restart state event)))
    (when interrupted
      (%emit-interrupted-turn state event interrupted context))
    (let ((target-seq (v3-to-v4-state-next-seq state)))
      (incf (v3-to-v4-state-next-seq state))
      (setf (v3-to-v4-state-time state) (%field event :time))
      (%observe-inherited-marker state event target-seq)
      (when (eq (%field event :type) :subagent/catalog)
        (push (%field event :data) (v3-to-v4-state-catalogs state)))
      (%observe-delivery state event)
      (let ((opaque (namespace-v3-opaque-event event)))
        (if (not (eq opaque event))
            (progn
              (vector-push-extend target-seq (v3-to-v4-state-mapping state))
              (emit-event context
                          (if (eql (%field opaque :seq) target-seq)
                              opaque
                              (%with-field opaque :seq target-seq))))
            (progn
              (unless (gethash (%field event :type) +released-v3-event-types+)
                (error 'session-format-unsupported-migration-error
                       :message (format nil
                                        "format v3 contains unknown event type \"~a\" at seq ~d"
                                        (%type-text (%field event :type))
                                        (%field event :seq))))
              (let ((remapped (remap-v3-references
                               event target-seq (v3-to-v4-state-mapping state))))
                (vector-push-extend target-seq (v3-to-v4-state-mapping state))
                (emit-event context
                            (migrate-v3-event-content
                             (lift-tool-result
                              (%rewrite-message-sources remapped)))))))))))

(defun transform-v3-run (state run context)
  "Expand RUN and convert each event in order."
  (loop for event across (session-format-event-run-expand run)
        do (transform-v3-event state event context)))

;;; ---------------------------------------------------------------------------
;;; Finishing: child catalog facts
;;; ---------------------------------------------------------------------------

(defun %existing-catalogs (state)
  "The catalog facts STATE's own log declared, keyed by child id.

A duplicate is refused, because a parent's catalog names each child once."
  (let ((existing (make-hash-table :test #'equal)))
    (dolist (data (reverse (v3-to-v4-state-catalogs state)))
      (let* ((fact (catalog-fact data))
             (id (%field fact :child-id)))
        (when (gethash id existing)
          (error 'session-format-unsupported-migration-error
                 :message (format nil "duplicate catalog child ~a" id)))
        (setf (gethash id existing) fact)))
    existing))

(defun %append-candidate-fact (state source existing context)
  "Merge one child SOURCE into EXISTING, emitting its catalog fact when new."
  (let* ((id (%field source :child-id))
         (fact (child-catalog-fact source))
         (declared (gethash id existing)))
    (if declared
        (progn
          (unless (eql (%field declared :child-created-at)
                       (%field source :child-created-at))
            (error 'session-format-unsupported-migration-error
                   :message (format nil "~a conflicts with its parent catalog"
                                    (child-catalog-subject source))))
          (when (and fact
                     (or (not (equal (%field declared :mode) (%field fact :mode)))
                         (not (equal (%field declared :label) (%field fact :label)))))
            (error 'session-format-unsupported-migration-error
                   :message (format nil "~a conflicts with its parent catalog"
                                    (child-catalog-subject source)))))
        (let ((entry (or fact
                         (list :version 1 :child-id id
                               :child-created-at (%field source :child-created-at)
                               :mode :unknown))))
          (setf (gethash id existing) entry)
          (emit-event context
                      (list :type :subagent/catalog
                            :seq (v3-to-v4-state-next-seq state)
                            :time (v3-to-v4-state-time state)
                            :data entry))
          (incf (v3-to-v4-state-next-seq state))))))

(defun finish-v3-migration (state context)
  "Emit the appended catalog facts and answer the target inherited cut."
  (let* ((input (v3-to-v4-state-input state))
         (cut (session-format-count (v3-to-v4-state-cut state)
                                    "V3 inherited event count"))
         (source-cut (session-format-count (v3-to-v4-state-source-cut state)
                                           "V3 source inherited event count"))
         (existing (%existing-catalogs state)))
    (let ((declared (%field input :source-inherited-event-count)))
      (when (and declared (not (eql source-cut declared)))
        (error 'session-format-error
               :message "format v3 inherited cut disagrees with its source marker")))
    (let ((foreign (v3-to-v4-state-foreign-delivery-seq state))
          (parent (%member-present-p (%field input :source-header) :parent-session)))
      (when (and foreign (or (not parent) (>= foreign source-cut)))
        (error 'session-format-error
               :message "current-generation delivery marker names the wrong Session")))
    (dolist (source (v3-to-v4-state-candidates state))
      (%append-candidate-fact state source existing context))
    cut))

;;; ---------------------------------------------------------------------------
;;; The public declaration
;;; ---------------------------------------------------------------------------

(defun create-session-format-v3-to-v4 (children)
  "Bind CHILDREN — a complete child evidence array, possibly empty — to a migration."
  (define-session-format-migration
   (make-session-format-migration
    :name "@deepseek-ai/dsh-session-format-v3-to-v4"
    :from-version 3
    :to-version 4
    :migrate-header #'migrate-v3-header
    :create-stage (lambda (input) (make-v3-to-v4-stage input children))
    :validate-target-header #'assert-released-v4-header)))
