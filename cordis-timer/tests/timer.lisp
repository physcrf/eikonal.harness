;;;; timer.lisp --- the timer service and its helpers
;;;;
;;;; Every test here runs a real SBCL timer, so each one waits out the delay it
;;;; scheduled.  The delays are short and the waits are several times longer, which
;;;; is what keeps them from depending on the machine's load.

(in-package #:cordis-timer/tests)

(in-suite timer-suite)

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(test the-service-provides-itself-and-mixes-its-helpers-onto-the-context
  (let ((root (cordis:make-context)))
    (let ((fiber (cordis:context-plugin root 'timer)))
      (is (eq :active (cordis:fiber-state fiber)))
      (is (timer-p (cordis:context-get root 'timer)))
      ;; the helpers are reachable by the original's names, and a mixed-in key is
      ;; a function of the callback and the delay alone: the reading context is
      ;; supplied by the accessor
      (is (functionp (cordis:context-get root 'timeout)))
      (is (functionp (cordis:context-get root 'interval)))
      (is (functionp (cordis:context-get root 'throttle)))
      (is (functionp (cordis:context-get root 'debounce))))))

(defvar *ticks* 0
  "What the timer callbacks of the current test have counted.

A callback runs on a timer thread, so the count lives in a special variable: the
reading thread then reloads it rather than keeping a stale copy in a register."
  )

(defmacro counting-callback ()
  "A callback that counts one tick."
  `(lambda () (incf *ticks*)))

(cordis:defplugin timer-alias-probe (:inject '(timer)) (ctx config)
  "Reach the deprecated aliases the way a plugin does: off the context.

The dependency is declared because a plugin reads only the services it injects."
  (declare (ignore config))
  (funcall (cordis:context-get ctx 'set-timeout) (counting-callback) 0.02)
  (funcall (cordis:context-get ctx 'set-interval) (counting-callback) 0.02))

(test the-deprecated-aliases-run-their-replacements
  ;; The aliases are reached off the context, which is what the mixin is for, and
  ;; the timers they hand out belong to the fiber that asked for them.
  (let* ((root (cordis:make-context))
         (timer (cordis:context-plugin root 'timer)))
    (declare (ignore timer))
    (setf *ticks* 0)
    (let ((fiber (cordis:context-plugin root 'timer-alias-probe)))
      (sleep 0.15)
      (is (>= *ticks* 2))
      (cordis:fiber-dispose fiber)
      (let ((after (progn (sleep 0.05) *ticks*)))
        (sleep 0.1)
        (is (= after *ticks*))))))

;;; ---------------------------------------------------------------------------
;;; Timeouts and intervals
;;; ---------------------------------------------------------------------------

(defun timeout-effects (fiber)
  "FIBER's effects registered by TIMER-TIMEOUT.

A fiber carries other effects too, such as the one registering the timer service
itself, so a test about a timeout counts only its own."
  (remove-if-not (lambda (meta) (equal "ctx.timeout()" (cordis:effect-meta-label meta)))
                 (cordis:fiber-get-effects fiber)))

(test a-timeout-runs-once-and-leaves-no-effect-behind
  ;; The fired callback disposes the effect it was registered under, so nothing is
  ;; left holding a timer that already ran.
  (let* ((root (cordis:make-context))
         (fiber (cordis:context-plugin root 'timer))
         (fired 0))
    (timer-timeout (cordis:fiber-ctx fiber) (lambda () (incf fired)) 0.02)
    (is (= 1 (length (timeout-effects fiber))))
    (sleep 0.15)
    (is (= 1 fired))
    (is (null (timeout-effects fiber)))))

(test a-pending-timeout-dies-with-the-fiber-that-asked-for-it
  ;; The effect belongs to the calling fiber, which is what makes a plugin's timers
  ;; go away with the plugin.
  (let* ((root (cordis:make-context))
         (fiber (cordis:context-plugin root 'timer))
         (fired 0))
    (timer-timeout (cordis:fiber-ctx fiber) (lambda () (incf fired)) 0.05)
    (cordis:fiber-dispose fiber)
    (sleep 0.15)
    (is (zerop fired))))

(test an-interval-runs-until-the-fiber-that-asked-for-it-goes-away
  (let* ((root (cordis:make-context))
         (fiber (cordis:context-plugin root 'timer))
         (fired 0))
    (timer-interval (cordis:fiber-ctx fiber) (lambda () (incf fired)) 0.02)
    (sleep 0.15)
    (is (>= fired 2))
    (cordis:fiber-dispose fiber)
    (let ((after (progn (sleep 0.1) fired)))
      ;; the count may have moved while the dispose ran, but not after it
      (sleep 0.1)
      (is (= after fired)))))

;;; ---------------------------------------------------------------------------
;;; Throttle and debounce
;;; ---------------------------------------------------------------------------

(test a-throttled-helper-runs-the-first-call-and-then-a-trailing-one
  (let* ((root (cordis:make-context))
         (fiber (cordis:context-plugin root 'timer))
         (calls '()))
    (let ((throttled (timer-throttle (cordis:fiber-ctx fiber)
                                     (lambda () (push :call calls)) 0.05)))
      (loop repeat 3 do (funcall (scheduled-call throttled)))
      ;; the first call is immediate, the two that followed within the delay wait
      (is (equal '(:call) calls))
      (sleep 0.2)
      (is (equal '(:call :call) calls)))))

(test a-throttled-helper-can-refuse-the-trailing-call
  (let* ((root (cordis:make-context))
         (fiber (cordis:context-plugin root 'timer))
         (calls '()))
    (let ((throttled (timer-throttle (cordis:fiber-ctx fiber)
                                     (lambda () (push :call calls)) 0.05 t)))
      (funcall (scheduled-call throttled))
      (funcall (scheduled-call throttled))
      (sleep 0.2)
      (is (equal '(:call) calls)))))

(test a-debounced-helper-runs-once-after-the-calls-stop
  (let* ((root (cordis:make-context))
         (fiber (cordis:context-plugin root 'timer))
         (calls '()))
    (let ((debounced (timer-debounce (cordis:fiber-ctx fiber)
                                     (lambda () (push :call calls)) 0.05)))
      (loop repeat 3
            do (funcall (scheduled-call debounced))
               (sleep 0.01))
      ;; each call restarted the wait, so nothing has run yet
      (is (null calls))
      (sleep 0.2)
      (is (equal '(:call) calls)))))

(test a-throttled-helper-is-cancelled-with-its-fiber
  (let* ((root (cordis:make-context))
         (fiber (cordis:context-plugin root 'timer))
         (calls '()))
    (let ((throttled (timer-throttle (cordis:fiber-ctx fiber)
                                     (lambda () (push :call calls)) 0.05)))
      (funcall (scheduled-call throttled))
      (funcall (scheduled-call throttled))
      ;; the trailing call is pending; disposing the fiber takes it away, and the
      ;; effect's own disposer does the same thing from outside
      (funcall (scheduled-dispose throttled))
      (sleep 0.2)
      (is (equal '(:call) calls)))))
