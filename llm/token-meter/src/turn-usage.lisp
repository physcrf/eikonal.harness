;;;; turn-usage.lisp --- exact provider accounting for one completed Turn
;;;;
;;;; Port of `token-meter/src/turn-usage.ts'.  No attempt is inferred from a usage
;;;; sample: any missing lifecycle boundary, incomplete attempt usage, unsafe
;;;; count, or contradictory exact total makes the whole disclosure unavailable.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Presence is tested by key, not by truth
;;;;     `cacheReadTokens !== undefined' and `totalTokens !== undefined' cannot be
;;;;     `(when ...)' here, because a stated zero is a real count and NIL is also
;;;;     what an absent member answers; %STATED-P decides both.
;;;;   Safe-integer overflow is checked after each add
;;;;     JavaScript loses precision past `Number.MAX_SAFE_INTEGER'; a Common Lisp
;;;;     integer would not, so %SAFE-SUM refuses the sum that crosses the bound
;;;;     explicitly, which is the original's `Number.isSafeInteger(total)'.
;;;;   `Map' insertion order is a list of seen keys
;;;;     The routes answer keeps first-seen order, which a hash table would not.

(in-package #:eikonal.harness.llm.token-meter)

(defconstant +max-safe-integer+ (1- (expt 2 53))
  "JavaScript's `Number.MAX_SAFE_INTEGER', the largest exact integer.")

(defun %is-count (value)
  "Whether VALUE is an exact count: a non-negative safe integer."
  (and (integerp value) (<= 0 value +max-safe-integer+)))

(defun %safe-sum (values)
  "The exact sum of VALUES, or NIL when any running total leaves the safe range."
  (let ((total 0))
    (dolist (value values total)
      (incf total value)
      (unless (<= total +max-safe-integer+)
        (return-from %safe-sum nil)))))

(defun %message-route (message)
  "MESSAGE's provider/model attribution, or NIL when either is empty."
  (let* ((source (message-source message))
         (provider (message-source-provider source))
         (model (message-source-model source)))
    (when (and (stringp provider) (plusp (length provider))
               (stringp model) (plusp (length model)))
      (list :provider provider :model model))))

(defun %stream-usage (stream)
  "The last `usage' chunk embedded in STREAM, as a usage plist."
  (let ((chunk (last-assistant-stream-chunk stream :usage)))
    (when chunk (getf chunk :usage))))

(defun %normalize-usage (usage route)
  "One attempt's exact accounting from USAGE, or NIL when it cannot be proven.

ROUTE, when present, is recorded as the attempt's attribution."
  (let* ((input (getf usage :input-tokens))
         (output (getf usage :output-tokens))
         (read-stated (%stated-p usage :cache-read-tokens))
         (write-stated (%stated-p usage :cache-write-tokens))
         (reason-stated (%stated-p usage :reasoning-tokens))
         (total-stated (%stated-p usage :total-tokens))
         (cache-read (getf usage :cache-read-tokens))
         (cache-write (getf usage :cache-write-tokens))
         (reasoning (getf usage :reasoning-tokens))
         (total (getf usage :total-tokens)))
    (when (and (%is-count input)
               (%is-count output)
               (or (not read-stated) (%is-count cache-read))
               (or (not write-stated) (%is-count cache-write))
               (or (not reason-stated)
                   (and (%is-count reasoning) (<= reasoning output))))
      (let ((known-prompt (%safe-sum (append (list input)
                                             (when read-stated (list cache-read))
                                             (when write-stated (list cache-write))))))
        (when known-prompt
          (let ((exact-total nil)
                (ok t))
            (if total-stated
                (if (%is-count total)
                    (let ((exact-prompt (- total output)))
                      (if (or (not (%is-count exact-prompt))
                              (< exact-prompt known-prompt)
                              (and read-stated write-stated (/= exact-prompt known-prompt)))
                          (setf ok nil)
                          (setf exact-total total)))
                    (setf ok nil))
                (if (or (not read-stated) (not write-stated))
                    (setf ok nil)
                    (let ((derived (%safe-sum (list known-prompt output))))
                      (if derived (setf exact-total derived) (setf ok nil)))))
            (when ok
              (append (list :input-tokens input
                            :output-tokens output
                            :total-tokens exact-total)
                      (when read-stated (list :cache-read-tokens cache-read))
                      (when write-stated (list :cache-write-tokens cache-write))
                      (when reason-stated (list :reasoning-tokens reasoning))
                      (when route (list :route route))))))))))

(defun %every-count (values)
  "Whether every element of VALUES is a count."
  (every #'%is-count values))

(defun %aggregate-attempts (attempts)
  "The exact aggregate over ATTEMPTS, or NIL when any required figure is unsafe.

An optional bucket is reported only when every attempt stated it; routes only when
every billed attempt carries attribution."
  (when attempts
    (let ((input (%safe-sum (mapcar (lambda (attempt) (getf attempt :input-tokens)) attempts)))
          (output (%safe-sum (mapcar (lambda (attempt) (getf attempt :output-tokens)) attempts)))
          (total (%safe-sum (mapcar (lambda (attempt) (getf attempt :total-tokens)) attempts))))
      (when (and input output total)
        (let* ((reads (mapcar (lambda (attempt)
                                (if (%stated-p attempt :cache-read-tokens)
                                    (getf attempt :cache-read-tokens)
                                    :absent))
                              attempts))
               (writes (mapcar (lambda (attempt)
                                 (if (%stated-p attempt :cache-write-tokens)
                                     (getf attempt :cache-write-tokens)
                                     :absent))
                               attempts))
               (reasons (mapcar (lambda (attempt)
                                  (if (%stated-p attempt :reasoning-tokens)
                                      (getf attempt :reasoning-tokens)
                                      :absent))
                                attempts))
               (cache-read (and (not (member :absent reads)) (%safe-sum reads)))
               (cache-write (and (not (member :absent writes)) (%safe-sum writes)))
               (reasoning (and (not (member :absent reasons)) (%safe-sum reasons)))
               (routes (when (every (lambda (attempt) (%stated-p attempt :route)) attempts)
                         (let ((seen '())
                               (out '()))
                           (dolist (attempt attempts (nreverse out))
                             (let* ((route (getf attempt :route))
                                    (key (list (getf route :provider) (getf route :model))))
                               (unless (member key seen :test #'equal)
                                 (push key seen)
                                 (push route out))))))))
          (append (list :uncached-input-tokens input
                        :output-tokens output
                        :total-tokens total)
                  (when cache-read (list :cache-read-tokens cache-read))
                  (when cache-write (list :cache-write-tokens cache-write))
                  (when reasoning (list :reasoning-tokens reasoning))
                  (when routes (list :routes (coerce routes 'vector)))))))))

(defun %same-attempt (state turn step)
  "Whether STATE names the same open/settled attempt as TURN/STEP."
  (and (eql (getf state :turn) turn) (eql (getf state :step) step)))

(defun derive-turn-token-usage (events)
  "Fold one complete Turn's durable lifecycle into exact token accounting.

EVENTS is the turn-local durable events from `turn/start' through `turn/end'.
Answers the exact aggregate usage plist, or NIL when it cannot be proven."
  (let ((state (list :kind :idle))
        (attempts '())
        (turn nil)
        (turn-set nil)
        (saw-end nil)
        (invalid nil))
    (labels ((close-open (&optional route)
               "Close an open attempt, recording ROUTE; answers whether it closed."
               (if (or (not (eq (getf state :kind) :open))
                       (not (%stated-p state :sample)))
                   nil
                   (let ((normalized (%normalize-usage (getf state :sample) route)))
                     (if (null normalized)
                         nil
                         (progn (setf attempts (append attempts (list normalized))) t))))))
      (loop for event across events
            while (not invalid)
            do (let ((type (event-type event))
                     (data (event-data event)))
                 (cond
                   ((eq type :turn/start)
                    (if (or turn-set (not (eq (getf state :kind) :idle)))
                        (setf invalid t)
                        (progn (setf turn (getf data :turn) turn-set t))))
                   ((not turn-set)
                    (setf invalid t)
                    (return))
                   ((eq type :turn/end)
                    (if (or (/= (getf data :turn) turn)
                            (not (eq (getf state :kind) :idle))
                            saw-end)
                        (setf invalid t)
                        (setf saw-end t)))
                   (saw-end
                    (setf invalid t)
                    (return))
                   ((eq type :step/start)
                    (if (or (/= (getf data :turn) turn)
                            (not (eq (getf state :kind) :idle)))
                        (setf invalid t)
                        (setf state (list :kind :open :turn turn :step (getf data :step)))))
                   ((eq type :llm/retry-started)
                    (if (or (/= (getf data :turn) turn)
                            (not (eq (getf state :kind) :settled))
                            (not (eq (getf state :by) :retry))
                            (not (%same-attempt state (getf data :turn) (getf data :step))))
                        (setf invalid t)
                        (setf state (list :kind :open :turn turn :step (getf data :step)))))
                   ((eq type :assistant/attempt)
                    (if (or (/= (getf data :turn) turn)
                            (not (eq (getf state :kind) :open))
                            (not (%same-attempt state (getf data :turn) (getf data :step))))
                        (setf invalid t)
                        (let* ((stream-sample (%stream-usage (getf data :stream)))
                               (sample (or stream-sample
                                           (and (%stated-p state :sample) (getf state :sample))))
                               (next (list :kind :open :turn turn :step (getf data :step))))
                          (when sample (setf (getf next :sample) sample))
                          (setf state next)
                          (if (close-open)
                              (setf state (list :kind :finish-closed :turn turn
                                                :step (getf data :step)))
                              (setf invalid t)))))
                   ((eq type :assistant/message)
                    (if (or (/= (getf data :turn) turn)
                            (not (eq (getf state :kind) :open))
                            (not (%same-attempt state (getf data :turn) (getf data :step))))
                        (setf invalid t)
                        (let ((sample (if (%stated-p data :usage)
                                          (getf data :usage)
                                          (%stream-usage (getf data :stream)))))
                          (when sample (setf state (%with-key state :sample sample)))
                          (if (close-open (%message-route (getf data :message)))
                              (setf state (list :kind :settled :turn turn
                                                :step (getf data :step) :by :message))
                              (setf invalid t)))))
                   ((eq type :llm/retry)
                    (if (or (/= (getf data :turn) turn)
                            (eq (getf state :kind) :idle)
                            (not (%same-attempt state (getf data :turn) (getf data :step))))
                        (setf invalid t)
                        (progn
                          (when (or (eq (getf state :kind) :settled)
                                    (and (eq (getf state :kind) :open) (not (close-open))))
                            (setf invalid t))
                          (unless invalid
                            (setf state (list :kind :settled :turn turn
                                              :step (getf data :step) :by :retry))))))
                   ((eq type :step/end)
                    (if (or (/= (getf data :turn) turn)
                            (eq (getf state :kind) :idle)
                            (not (%same-attempt state (getf data :turn) (getf data :step))))
                        (setf invalid t)
                        (progn
                          (when (and (eq (getf state :kind) :open) (not (close-open)))
                            (setf invalid t))
                          (unless invalid (setf state (list :kind :idle)))))))))
      (if (or invalid (not saw-end) (not (eq (getf state :kind) :idle)))
          nil
          (%aggregate-attempts attempts)))))
