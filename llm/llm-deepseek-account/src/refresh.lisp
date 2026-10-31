;;;; refresh.lisp --- the background listing refresh and its notification
;;;;
;;;; The host half of rc.4 `model-listing-refresh': after the first use, a
;;;; background tick re-reads the account listing once it is older than
;;;; `modelsMaxAgeMs', keeps the last listing on failure (warning once per
;;;; streak), and emits `llm/models-updated' after a successful refresh.
;;;;
;;;; Differences from the original:
;;;;   The fetch is injected
;;;;     The account service (token exchange and the `/models' request) is not
;;;;     ported; the caller supplies a `fetch' of the settings and a `token'
;;;;     reader, and this module owns the decision, the single-flight rule, the
;;;;     timer, and the notification.
;;;;   One tick and an optional thread
;;;;     `REFRESH-TICK' is the whole pass and what tests call; the thread only
;;;;     repeats it, because this port has no shared event loop.

(in-package #:eikonal.harness.llm.llm-deepseek-account)

(defstruct (account-refresh
            (:constructor %make-account-refresh
                (&key catalog settings token fetch emit now sleep interval-ms)))
  "The listing refresh loop over injected seams.

SETTINGS answers the catalog settings plist, TOKEN the account token (or NIL when
signed out), and FETCH one listing for the settings.  EMIT receives
`(EVENT-NAME PAYLOAD)', which is how the host publishes `llm/models-updated'."
  (catalog nil)
  (settings (lambda () (list :url "" :timeout-ms 0 :max-age-ms 0)))
  (token (lambda () nil))
  (fetch (lambda (settings) (declare (ignore settings)) nil))
  (emit nil)
  (now (lambda () 0))
  (sleep (lambda (ms) (declare (ignore ms)) nil))
  (interval-ms 60000)
  (disposed-p nil)
  (thread nil)
  (passes 0))

(defun %emit-models-updated (refresh)
  (let ((emit (account-refresh-emit refresh))
        (catalog (account-refresh-catalog refresh)))
    (when emit
      (funcall emit 'llm/models-updated
               (list :provider +provider+
                     :listing (getf (catalog-current catalog) :listing))))))

(defun make-account-refresh (&key catalog settings token fetch emit now sleep interval-ms)
  "Build a refresh loop; CATALOG's `changed' callback announces the new listing."
  (when (and catalog (null (account-model-catalog-changed catalog)))
    (setf (account-model-catalog-changed catalog)
          (lambda (catalog)
            (declare (ignore catalog))
            nil)))
  (let* ((previous (and catalog (account-model-catalog-changed catalog)))
         (refresh (%make-account-refresh
                   :catalog catalog
                   :settings (or settings (lambda () (list :url "" :timeout-ms 0
                                                           :max-age-ms 0)))
                   :token (or token (lambda () nil))
                   :fetch (or fetch (lambda (settings)
                                      (declare (ignore settings))
                                      nil))
                   :emit emit
                   :now (or now (lambda () (real-time-ms)))
                   :sleep (or sleep (lambda (ms) (sleep (/ ms 1000))))
                   :interval-ms (or interval-ms 60000))))
    (when catalog
      (setf (account-model-catalog-changed catalog)
            (lambda (catalog)
              (%emit-models-updated refresh)
              (when previous (funcall previous catalog)))))
    refresh))

(defun real-time-ms ()
  "Wall-clock epoch milliseconds."
  (let ((secs (get-universal-time)))
    (* secs 1000)))

(defun %refresh-load (refresh settings now)
  "Load one listing for SETTINGS, recording success or failure."
  (let* ((catalog (account-refresh-catalog refresh))
         (generation (catalog-begin-load catalog)))
    (unless generation
      (return-from %refresh-load (list :action :inflight)))
    (handler-case
        (let ((listing (funcall (account-refresh-fetch refresh) settings)))
          (catalog-record-load catalog generation listing now)
          (list :action :loaded :listing listing))
      (error (condition)
        (let ((failure (catalog-record-failure catalog generation now)))
          (list :action :failed
                :warning (getf failure :warning)
                :error (princ-to-string condition)))))))

(defun refresh-tick (refresh &optional now)
  "Run one refresh pass, answering `(:action …)'.

A first access loads; a stale listing refreshes; a fresh one does nothing; a
signed-out token never fetches."
  (let* ((now (or now (funcall (account-refresh-now refresh))))
         (settings (funcall (account-refresh-settings refresh)))
         (token (funcall (account-refresh-token refresh)))
         (view (catalog-view (account-refresh-catalog refresh) settings token now)))
    (incf (account-refresh-passes refresh))
    (case (getf view :action)
      ((:wait :refresh) (%refresh-load refresh settings now))
      (t (list :action :none)))))

(defun refresh-loop-start (refresh)
  "Start the background tick, answering REFRESH.  Idempotent."
  (unless (account-refresh-thread refresh)
    (setf (account-refresh-thread refresh)
          (sb-thread:make-thread
           (lambda ()
             (loop while (not (account-refresh-disposed-p refresh))
                   do (funcall (account-refresh-sleep refresh)
                               (account-refresh-interval-ms refresh))
                      (unless (account-refresh-disposed-p refresh)
                        (handler-case (refresh-tick refresh)
                          (error () nil)))))
           :name "account-listing-refresh")))
  refresh)

(defun refresh-loop-stop (refresh)
  "Stop the background tick and wait for it, answering REFRESH.  Idempotent."
  (setf (account-refresh-disposed-p refresh) t)
  (let ((thread (account-refresh-thread refresh)))
    (when (and thread (sb-thread:thread-alive-p thread))
      (sb-thread:join-thread thread)))
  (setf (account-refresh-thread refresh) nil)
  refresh)

(defun install-account-refresh (ctx &key catalog settings token fetch emit
                                     (interval-ms 60000) (start t))
  "Install the refresh loop on CTX, stopping it when CTX's fiber disposes.

SETTINGS, TOKEN, and FETCH are the account service's seams; EMIT defaults to the
context's event emitter (`llm/models-updated')."
  (let ((refresh
          (make-account-refresh
           :catalog catalog
           :settings settings
           :token token
           :fetch fetch
           :emit (or emit
                     (lambda (event payload)
                       (cordis:context-emit ctx event payload)))
           :interval-ms interval-ms)))
    (cordis:context-effect ctx
                           (lambda ()
                             (lambda () (refresh-loop-stop refresh)))
                           "account-listing-refresh.stop")
    (when start (refresh-loop-start refresh))
    refresh))
