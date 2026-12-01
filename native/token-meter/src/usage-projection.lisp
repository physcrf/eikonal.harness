;;;; usage-projection.lisp --- durable provider usage and context occupancy
;;;;
;;;; Port of `token-meter/src/usage-projection.ts'.  Two projection units: the
;;;; cumulative provider usage fold, and the context-occupancy fold that pairs the
;;;; newest usage sample with the newest route capacity and reprices the surface's
;;;; movement since the sample.
;;;;
;;;; Differences from the original:
;;;;
;;;;   An optional member is tested by key presence
;;;;     The original tests `undefined' against a number; here `GETF' answers NIL
;;;;     for an absent member and for a stated zero alike, so %STATED-P is what
;;;;     decides whether `pressureTokens', `sampledSurfaceTokens', `claim', and
;;;;     `contextWindow' are present.  A zero is a real value for all of them.
;;;;   A rewritten state is compared before it is built
;;;;     The registry suppresses downstream work only when APPLY answers the same
;;;;     object, so every branch that would rewrite a member first checks whether
;;;;     the value actually moves — the original's own reference comparisons.

(in-package #:eikonal.harness.native.token-meter)

;;; ---------------------------------------------------------------------------
;;; Presence helpers
;;; ---------------------------------------------------------------------------

(defun %stated-p (plist key)
  "Whether PLIST states KEY at all, whatever its value."
  (loop for (candidate) on plist by #'cddr thereis (eq candidate key)))

(defun %without-key (plist key)
  "PLIST without its KEY entry."
  (loop for (candidate value) on plist by #'cddr
        unless (eq candidate key) append (list candidate value)))

(defun %with-key (plist key value)
  "PLIST with KEY bound to VALUE."
  (append (%without-key plist key) (list key value)))

;;; ---------------------------------------------------------------------------
;;; Provider usage readings
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +token-usage-projection-key+ "tokenUsage"
  :test #'equalp
  :documentation "The cumulative provider usage projection key.")

(alexandria:define-constant +context-pressure-projection-key+ "contextPressure"
  :test #'equalp
  :documentation "The context occupancy projection key.")

(defun %zero-buckets ()
  "The four disjoint usage buckets at zero."
  (list :uncached-input-tokens 0
        :output-tokens 0
        :cache-read-tokens 0
        :cache-write-tokens 0))

(defun %buckets-from (usage)
  "USAGE's disjoint buckets; an absent cache bucket is zero here."
  (list :uncached-input-tokens (token-usage-input-tokens usage)
        :output-tokens (token-usage-output-tokens usage)
        :cache-read-tokens (or (token-usage-cache-read-tokens usage) 0)
        :cache-write-tokens (or (token-usage-cache-write-tokens usage) 0)))

(defun %buckets-equal (left right)
  "Whether two bucket plists carry the same four counts."
  (and (eql (getf left :uncached-input-tokens) (getf right :uncached-input-tokens))
       (eql (getf left :output-tokens) (getf right :output-tokens))
       (eql (getf left :cache-read-tokens) (getf right :cache-read-tokens))
       (eql (getf left :cache-write-tokens) (getf right :cache-write-tokens))))

(defun %add-replacing (totals previous next)
  "TOTALS with PREVIOUS removed and NEXT added, bucket by bucket."
  (list :uncached-input-tokens (+ (getf totals :uncached-input-tokens)
                                  (- (or (and previous (getf previous :uncached-input-tokens)) 0))
                                  (getf next :uncached-input-tokens))
        :output-tokens (+ (getf totals :output-tokens)
                          (- (or (and previous (getf previous :output-tokens)) 0))
                          (getf next :output-tokens))
        :cache-read-tokens (+ (getf totals :cache-read-tokens)
                              (- (or (and previous (getf previous :cache-read-tokens)) 0))
                              (getf next :cache-read-tokens))
        :cache-write-tokens (+ (getf totals :cache-write-tokens)
                               (- (or (and previous (getf previous :cache-write-tokens)) 0))
                               (getf next :cache-write-tokens))))

(defun %usage-of (event)
  "The usage one durable assistant settlement reports for its attempt, if any.

An `assistant/message' states `usage' directly; otherwise the last `usage' chunk
embedded in the event's stream is the sample."
  (let ((type (event-type event))
        (data (event-data event)))
    (cond
      ((and (eq type :assistant/message) (%stated-p data :usage))
       (getf data :usage))
      ((or (eq type :assistant/message) (eq type :assistant/attempt))
       (let ((chunk (last-assistant-stream-chunk (getf data :stream) :usage)))
         (when chunk (getf chunk :usage))))
      (t nil))))

(defun %pressure-from (usage)
  "Prompt-side pressure of one request: input plus cache traffic, no output."
  (+ (token-usage-input-tokens usage)
     (or (token-usage-cache-read-tokens usage) 0)
     (or (token-usage-cache-write-tokens usage) 0)))

;;; ---------------------------------------------------------------------------
;;; The token-usage unit
;;; ---------------------------------------------------------------------------

(defun %buckets-schema ()
  "The four-bucket object schema."
  (schemastery:schema-object
   (list :uncached-input-tokens (schemastery:schema-natural)
         :output-tokens (schemastery:schema-natural)
         :cache-read-tokens (schemastery:schema-natural)
         :cache-write-tokens (schemastery:schema-natural))))

(defparameter +token-usage-state-schema+
  (schemastery:schema-object
   (list :totals (%buckets-schema)
         :last (schemastery:schema-union
                (list (schemastery:schema-object
                       (list :turn (schemastery:schema-natural)
                             :step (schemastery:schema-natural)
                             :buckets (%buckets-schema)))
                      (schemastery:schema-const 'null)))))
  "The token-usage unit's checkpoint: cumulative totals plus the newest sample.")

(defun %token-usage-apply (state event)
  "Fold one committed EVENT into the cumulative provider usage.

An `llm/retry-started' for the sampled attempt closes its replacement slot, so the
retried attempt adds to the total instead of replacing the failed sample."
  (let ((type (event-type event))
        (data (event-data event)))
    (cond
      ((eq type :llm/retry-started)
       (let ((last (getf state :last)))
         (if (and (consp last)
                  (eql (getf last :turn) (getf data :turn))
                  (eql (getf last :step) (getf data :step)))
             (list :totals (getf state :totals) :last 'null)
             state)))
      ((not (or (eq type :assistant/message) (eq type :assistant/attempt))) state)
      (t
       (let ((sample (%usage-of event)))
         (if (null sample)
             state
             (let* ((turn (getf data :turn))
                    (step (getf data :step))
                    (buckets (%buckets-from sample))
                    (last (getf state :last))
                    (previous (and (consp last)
                                   (eql (getf last :turn) turn)
                                   (eql (getf last :step) step)
                                   (getf last :buckets))))
               (if (and previous (%buckets-equal previous buckets))
                   state
                   (list :totals (%add-replacing (getf state :totals) previous buckets)
                         :last (list :turn turn :step step :buckets buckets))))))))))

(defparameter +token-usage-projection-definition+
  (make-projection-definition
   :key +token-usage-projection-key+
   :state-schema +token-usage-state-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (list :totals (%zero-buckets) :last 'null))
   :apply #'%token-usage-apply
   :wire-view-schema (%buckets-schema)
   :wire-view (lambda (state) (getf state :totals))
   :state-version 2)
  "The `tokenUsage' unit: cumulative provider-reported usage for a whole log.")

;;; ---------------------------------------------------------------------------
;;; The context-pressure unit
;;; ---------------------------------------------------------------------------

(defun %positive-schema ()
  "A schema accepting integers of one or more."
  (schemastery:schema-min (schemastery:schema-step (schemastery:schema-number) 1) 1))

(defparameter +context-pressure-state-schema+
  (schemastery:schema-object
   (list :context-window (%positive-schema)
         :pressure-tokens (schemastery:schema-natural)
         :surface-tokens (schemastery:schema-natural)
         :sampled-surface-tokens (schemastery:schema-natural)
         :claim (schemastery:schema-object
                 (list :start (schemastery:schema-natural)
                       :end (schemastery:schema-natural)
                       :tokens (schemastery:schema-natural)))))
  "The context-pressure unit's checkpoint: last-wins slots plus the surface total.")

(defparameter +context-pressure-wire-schema+
  (schemastery:schema-object
   (list :pressure-tokens (schemastery:schema-natural)
         :projected-tokens (schemastery:schema-natural)
         :context-window (%positive-schema)))
  "The context-pressure unit's client view schema.")

(defun %context-pressure-view (state)
  "The client view: the sample, the projection, and the newest capacity."
  (let ((has-window (%stated-p state :context-window))
        (has-pressure (%stated-p state :pressure-tokens))
        (has-sampled (%stated-p state :sampled-surface-tokens)))
    (append (when has-window (list :context-window (getf state :context-window)))
            (when has-pressure (list :pressure-tokens (getf state :pressure-tokens)))
            (when (and has-pressure has-sampled)
              (list :projected-tokens
                    (max 0 (+ (getf state :pressure-tokens)
                              (getf state :surface-tokens)
                              (- (getf state :sampled-surface-tokens)))))))))

(defun %context-pressure-apply (state event)
  "Fold one committed EVENT into the context-occupancy unit.

Each slot is an independent last-wins record; the surface total rides
FOLD-SURFACE-PROJECTION so a replacement shrinks it by its logged shadow price.  A
usage sample is stamped before the same event joins the surface, so an
`assistant/message' anchors against the surface its own request saw."
  (let* ((fold (fold-surface-projection (getf state :claim) event))
         (next state)
         (data (event-data event)))
    (when (eq (event-type event) :request/context)
      (let ((current (%stated-p next :context-window)))
        (if (%stated-p data :context-window)
            (let ((window (getf data :context-window)))
              (unless (and current (eql window (getf next :context-window)))
                (setf next (%with-key next :context-window window))))
            (when current
              (setf next (%without-key next :context-window))))))
    (let ((usage (%usage-of event)))
      (when usage
        (let ((pressure (%pressure-from usage))
              (surface (getf next :surface-tokens)))
          (unless (and (%stated-p next :pressure-tokens)
                       (eql pressure (getf next :pressure-tokens))
                       (%stated-p next :sampled-surface-tokens)
                       (eql surface (getf next :sampled-surface-tokens)))
            (setf next (%with-key (%with-key next :pressure-tokens pressure)
                                  :sampled-surface-tokens surface))))))
    (let ((delta (getf fold :delta-tokens)))
      (unless (zerop delta)
        (setf next (%with-key next :surface-tokens
                              (+ (getf next :surface-tokens) delta)))))
    ;; A defined fold claim is always freshly built, so presence decides the
    ;; bookkeeping: no claim before or after this event leaves NEXT as it is.
    (if (and (not (%stated-p state :claim)) (null (getf fold :claim)))
        next
        (let ((without (%without-key next :claim)))
          (if (getf fold :claim)
              (%with-key without :claim (getf fold :claim))
              without)))))

(defparameter +context-pressure-projection-definition+
  (make-projection-definition
   :key +context-pressure-projection-key+
   :state-schema +context-pressure-state-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (list :surface-tokens 0))
   :apply #'%context-pressure-apply
   :wire-view-schema +context-pressure-wire-schema+
   :wire-view #'%context-pressure-view
   :state-version 5)
  "The `contextPressure' unit: newest pressure, newest capacity, projected next.")
