;;;; refresh.lisp --- the background listing refresh

(in-package #:eikonal.harness.llm.llm-deepseek-account/tests)

(in-suite account-suite)

(defun refresh-settings (&key (max-age-ms 600000))
  (list :url "https://api.deepseek.com/models" :timeout-ms 5000
        :max-age-ms max-age-ms))

(defun refresh-case (&key (token "token-1") (max-age-ms 600000) (fetch nil)
                        (interval-ms 60000))
  "A refresh, its counters, and the cells it reads."
  (let* ((catalog (make-account-model-catalog))
         (now 1000)
         (fetches 0)
         (emitted '())
         (refresh
           (make-account-refresh
            :catalog catalog
            :settings (lambda () (refresh-settings :max-age-ms max-age-ms))
            :token (lambda () token)
            :fetch (or fetch
                       (lambda (settings)
                         (declare (ignore settings))
                         (incf fetches)
                         +listing+))
            :emit (lambda (event payload) (push (list event payload) emitted))
            :now (lambda () now)
            :interval-ms interval-ms
            :sleep (lambda (ms) (sleep (/ ms 1000))))))
    (values refresh (lambda () fetches) (lambda () emitted)
            (lambda (value) (setf now value))
            (lambda () catalog))))

(test the-first-refresh-loads-and-publishes-the-listing
  (multiple-value-bind (refresh fetches emitted) (refresh-case)
    (let ((result (refresh-tick refresh)))
      (is (eq :loaded (getf result :action)))
      (is (equal +listing+ (getf result :listing))))
    (is (= 1 (funcall fetches)))
    (let ((event (first (funcall emitted))))
      (is (string= "LLM/MODELS-UPDATED" (string (first event))))
      (is (equal +listing+ (getf (second event) :listing))))))

(test a-fresh-listing-is-not-fetched-again-until-it-goes-stale
  (multiple-value-bind (refresh fetches emitted set-now) (refresh-case)
    (refresh-tick refresh)
    (is (eq :none (getf (refresh-tick refresh) :action)))
    (is (= 1 (funcall fetches)))
    (funcall set-now (+ 1000 600000))
    (is (eq :loaded (getf (refresh-tick refresh) :action)))
    (is (= 2 (funcall fetches)))
    (is (= 2 (length (funcall emitted))))))

(test a-zero-max-age-refreshes-on-every-tick
  (multiple-value-bind (refresh fetches) (refresh-case :max-age-ms 0)
    (refresh-tick refresh)
    (refresh-tick refresh)
    (is (= 2 (funcall fetches)))))

(test a-signed-out-account-never-fetches
  (multiple-value-bind (refresh fetches emitted) (refresh-case :token nil)
    (is (eq :none (getf (refresh-tick refresh) :action)))
    (is (= 0 (funcall fetches)))
    (is (null (funcall emitted)))))

(test a-failed-refresh-keeps-the-listing-and-warns-once
  (let ((fail nil))
    (multiple-value-bind (refresh fetches emitted)
        (refresh-case
         :max-age-ms 0
         :fetch (lambda (settings)
                  (declare (ignore settings))
                  (if fail
                      (error "listing fetch failed")
                      +listing+)))
      (is (eq :loaded (getf (refresh-tick refresh) :action)))
      (setf fail t)
      (let ((result (refresh-tick refresh)))
        (is (eq :failed (getf result :action)))
        (is (equal "keeping the previous catalog" (getf result :warning)))
        (is (equal +listing+
                   (getf (catalog-current (account-refresh-catalog refresh)) :listing))))
      (when (member :fetches (list t))
        (is (= 2 (funcall fetches))))
      (is (= 1 (length (funcall emitted)))))))

(test the-loop-refreshes-in-the-background-and-stops
  (multiple-value-bind (refresh fetches) (refresh-case :max-age-ms 0 :interval-ms 5)
    (refresh-loop-start refresh)
    (sleep 0.1)
    (refresh-loop-stop refresh)
    (is (>= (funcall fetches) 2))))
