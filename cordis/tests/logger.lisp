;;;; logger.lisp --- facade, exporters, formatting

(in-package #:cordis/tests)

(in-suite cordis-suite)

(defvar *logger-context* nil
  "Context captured by LOGGER-PLUGIN, used to derive its logger name.")

(defplugin logger-plugin () (ctx config)
  (declare (ignore config))
  (setf *logger-context* ctx))

(defun make-capturing-exporter (box &key levels)
  "Build an exporter pushing each message's type onto the list in BOX's car.

BOX is a one-element list used as a mutable cell, because the exporter's closure
cannot assign the caller's variable."
  (make-exporter :levels levels
                 :export-fn (lambda (message)
                              (push (message-type message) (car box)))))

(defun logger-for (root &optional name)
  "Create a facade for ROOT's logging service."
  (make-instance 'logger :name (or name "test")
                         :service (context-logger-service root)))

(test logger-name-follows-the-fiber
  (with-root (root)
    (is (equal "root" (logger-name (context-logger root))))
    (setf *logger-context* nil)
    (context-plugin root 'logger-plugin)
    (is (equal "logger-plugin" (logger-name (context-logger *logger-context*))))
    ;; an explicit name wins
    (is (equal "explicit" (logger-name (context-logger root "explicit"))))))

(test logger-intercept-config-supplies-name-and-level
  (with-root (root)
    (let ((scoped (context-intercept root 'logger '(:name "custom" :level 0))))
      (setf *logger-context* nil)
      (context-plugin scoped 'logger-plugin)
      (let ((logger (context-logger *logger-context*)))
        (is (equal "custom" (logger-name logger)))
        (is (= 0 (logger-level logger)))))))

(test format-renders-placeholders
  (let ((exporter (make-exporter)))
    (is (equal "value=7"
               (format-log exporter
                           (make-message :name "t" :args '("value=%d" 7)))))
    (is (equal "half 0.5"
               (format-log exporter
                           (make-message :name "t" :args '("half %s" 0.5)))))
    (is (equal "50%"
               (format-log exporter
                           (make-message :name "t" :args '("50%%")))))))

(test format-appends-surplus-arguments
  (let ((exporter (make-exporter)))
    (is (equal "a b 1 2"
               (format-log exporter
                           (make-message :name "t" :args '("a b" 1 2)))))
    ;; a non-string first argument is treated as an object to print
    (is (equal "1 2"
               (format-log exporter
                           (make-message :name "t" :args '(1 2)))))))

(test format-expands-an-error-first-argument
  (let ((exporter (make-exporter))
        (condition (make-condition 'simple-error
                                   :format-control "boom"
                                   :format-arguments nil)))
    (is (equal "boom"
               (format-log exporter
                           (make-message :name "t" :type :error :level 0
                                         :args (list condition)))))))

(test format-clamps-long-lines
  (let ((exporter (make-exporter :max-length 5)))
    (is (equal "abcde..."
               (format-log exporter
                           (make-message :name "t" :args '("abcdefghij")))))
    ;; each line is clamped independently
    (is (equal (format nil "abcde...~%klmno...")
               (format-log exporter
                           (make-message :name "t"
                                         :args (list (format nil "abcdefghij~%klmnopqrst"))))))))

(test format-respects-exporter-specific-formatters
  (let* ((formatters (make-hash-table))
         (exporter (make-exporter :formatters formatters)))
    (setf (gethash #\x formatters)
          (lambda (value exporter message)
            (declare (ignore exporter message))
            (format nil "<~a>" value)))
    (is (equal "<7>"
               (format-log exporter
                           (make-message :name "t" :args '("%x" 7)))))))

(test exporter-threshold-follows-name-then-default-then-logger
  (with-root (root)
    (let* ((levels (make-hash-table :test 'equal))
           (exporter (make-exporter :levels levels))
           (logger (logger-for root "named")))
      ;; no entries at all: the logger's own level applies
      (is (= +log-info+ (logger-exporter-threshold logger exporter)))
      (setf (logger-level logger) +log-debug+)
      (is (= +log-debug+ (logger-exporter-threshold logger exporter)))
      ;; an exporter-wide default overrides the logger
      (setf (gethash :default levels) +log-warn+)
      (is (= +log-warn+ (logger-exporter-threshold logger exporter)))
      ;; a per-name entry overrides the default
      (setf (gethash "named" levels) +log-error+)
      (is (= +log-error+ (logger-exporter-threshold logger exporter))))))

(test exporter-filters-by-threshold
  (with-root (root)
    (let* ((service (context-logger-service root))
           (box (list nil))
           (levels (make-hash-table :test 'equal))
           (exporter (make-capturing-exporter box :levels levels)))
      ;; the original ranks ERROR < INFO < WARN < DEBUG, and an exporter's
      ;; threshold is the least severe level it accepts
      (setf (gethash :default levels) +log-debug+)
      (setf (gethash "quiet" levels) +log-error+)
      (logger-service-add-exporter root exporter)
      (let ((quiet (make-instance 'logger :name "quiet" :service service)))
        (logger-error quiet "e")
        (logger-warn quiet "w")
        (logger-info quiet "i"))
      (is (equal '(:error) (reverse (car box))))
      (setf (car box) '())
      (let ((loud (make-instance 'logger :name "loud" :service service)))
        (logger-debug loud "d")
        (logger-error loud "e"))
      (is (equal '(:debug :error) (reverse (car box)))))))

(test default-exporter-buffers-messages
  (with-root (root)
    (let ((service (context-logger-service root)))
      (setf (logger-service-buffer-size service) 2)
      (let ((logger (make-instance 'logger :name "buf" :service service)))
        (logger-error logger "first")
        (logger-error logger "second")
        (logger-error logger "third"))
      (is (= 2 (length (logger-service-buffer service))))
      (is (equal '("second" "third")
                 (mapcar (lambda (message)
                           (format-log (make-exporter) message))
                         (logger-service-buffer service)))))))

(test exporter-is-released-with-its-fiber
  (with-root (root)
    (let ((box (list nil)))
      (let ((fiber (context-plugin
                    root
                    (lambda (ctx config)
                      (declare (ignore config))
                      (logger-service-add-exporter
                       ctx (make-capturing-exporter box))))))
        (is (eq :active (fiber-state fiber)))
        (logger-error (logger-for root) "delivered")
        (is (equal '(:error) (car box)))
        (fiber-dispose fiber)
        (setf (car box) '())
        (logger-error (logger-for root) "dropped")
        (is (null (car box)))))))

(test exporter-count-tracks-registration
  (with-root (root)
    (let ((service (context-logger-service root)))
      ;; the default buffering exporter
      (is (= 1 (hash-table-count (logger-service-exporters service))))
      (let ((fiber (context-plugin
                    root
                    (lambda (ctx config)
                      (declare (ignore config))
                      (logger-service-add-exporter
                       ctx (make-capturing-exporter (list nil)))))))
        (is (= 2 (hash-table-count (logger-service-exporters service))))
        (fiber-dispose fiber)
        (is (= 1 (hash-table-count (logger-service-exporters service))))))))

(test message-sequence-numbers-increase
  (with-root (root)
    (let ((box (list nil)))
      (logger-service-add-exporter
       root
       (make-exporter :export-fn (lambda (message)
                                   (push (message-sn message) (car box)))))
      (let ((logger (logger-for root)))
        (logger-error logger "a")
        (logger-error logger "b"))
      (is (= 2 (length (car box))))
      (is (apply #'< (reverse (car box)))))))

(test logger-expands-a-lone-aggregate-error
  (with-root (root)
    (let ((box (list nil)))
      (logger-service-add-exporter
       root
       (make-exporter :export-fn (lambda (message)
                                   (push (format-log (make-exporter) message)
                                         (car box)))))
      (logger-error
       (logger-for root)
       (make-condition 'aggregate-error
                       :errors (list (make-condition 'simple-error
                                                     :format-control "first"
                                                     :format-arguments nil)
                                     (make-condition 'simple-error
                                                     :format-control "second"
                                                     :format-arguments nil))))
      ;; one record per member, not one blob
      (is (equal '("first" "second") (reverse (car box)))))))

(test logger-keeps-an-aggregate-error-when-it-is-not-alone
  ;; the expansion only applies to a single argument, as in the original
  (with-root (root)
    (let ((box (list nil)))
      (logger-service-add-exporter
       root
       (make-exporter :export-fn (lambda (message)
                                   (push (message-args message) (car box)))))
      (logger-error (logger-for root)
                    (make-condition 'aggregate-error
                                    :errors (list (make-condition 'simple-error
                                                                  :format-control "only"
                                                                  :format-arguments nil)))
                    "extra")
      (is (= 1 (length (car box))))
      (is (= 2 (length (first (car box))))))))

(test logger-code-and-colour
  (is (integerp (logger-code "name" 3)))
  (is (integerp (logger-code "name" 1)))
  ;; no palette selected means no colour index
  (is (null (logger-code "name" nil)))
  (let ((coloured (logger-color (make-exporter :colors 3) 6 "x")))
    (is (char= #\Escape (char coloured 0)))
    (is (search "x" coloured)))
  ;; an exporter without colours prints the value unchanged
  (is (equal "x" (logger-color (make-exporter) 6 "x"))))

(test logger-serializes-concurrent-pushes
  ;; Tool workers log from lparallel threads; the buffer's NCONC and the message
  ;; sequence number were both read-modify-write without a lock.
  (with-root (root)
    (let* ((service (context-logger-service root))
           (logger (logger-for root "concurrent"))
           (threads (loop for worker below 8
                          collect (sb-thread:make-thread
                                   (lambda ()
                                     (dotimes (index 50)
                                       (logger-info logger "~d/~d" worker index)))))))
      (dolist (thread threads) (sb-thread:join-thread thread))
      (let ((buffer (logger-service-buffer service)))
        (is (= 400 (length buffer)))
        (is (= 400 (length (remove-duplicates
                            (mapcar #'message-sn buffer)))))))))
