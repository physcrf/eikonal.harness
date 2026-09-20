;;;; logger-console.lisp --- the line a console exporter writes

(in-package #:cordis-logger-console/tests)

(in-suite logger-console-suite)

;;; ---------------------------------------------------------------------------
;;; The line
;;; ---------------------------------------------------------------------------

(test a-line-carries-the-level-tag-the-name-and-the-body
  (console-exporter)
  ;; a line is newline-terminated, the way `console.log` writes one
  (is (equal (format nil "[I] app hello~%") (render (a-message)))))

(test the-tag-is-the-first-letter-of-the-type-upper-cased
  (console-exporter)
  (is (equal (format nil "[W] app hello~%") (render (a-message :type :warn))))
  (is (equal (format nil "[E] app hello~%") (render (a-message :type :error))))
  (is (equal (format nil "[D] app hello~%") (render (a-message :type :debug)))))

(test the-body-is-formatted-with-the-logging-placeholders
  (console-exporter)
  ;; the trailing arguments are appended space-separated, which FORMAT-LOG does
  (is (equal (format nil "[I] app value 42~%")
             (render (a-message :args (list "%s" "value" 42)))))
  (is (equal (format nil "[I] app 7~%") (render (a-message :args (list "%d" 7))))))

(test a-continuation-line-is-indented-under-the-first
  (console-exporter)
  ;; the tag is three characters wide and the margin is one, so a continuation
  ;; line's text starts four characters in
  (is (equal (format nil "[I] app first~%    second~%")
             (render (a-message :args (list (format nil "first~%second")))))))

;;; ---------------------------------------------------------------------------
;;; Colours
;;; ---------------------------------------------------------------------------

(test colours-are-off-until-a-caller-asks-for-them
  (console-exporter)
  (is (not (search (string #\Escape) (render (a-message)))))
  (console-exporter (list :colors 1))
  (is (search (string #\Escape) (render (a-message)))))

(test colouring-a-name-does-not-change-the-columns
  ;; the escapes are width a reader never sees, so the padded column has to
  ;; count them or a coloured line would push the body to the right
  (console-exporter (list :label (list :width 10)))
  (let ((plain (render (a-message))))
    (console-exporter (list :colors 1 :label (list :width 10)))
    (let ((coloured (render (a-message))))
      (is (equal plain (strip-escapes coloured)))
      ;; "[I]" is three characters, then a space, then the ten-wide name column,
      ;; then the space that separates it from the body
      (is (= 15 (search "hello" plain))))))

(test a-right-aligned-label-puts-the-tag-after-the-name
  (console-exporter (list :label (list :width 10 :align :right)))
  (let ((line (render (a-message))))
    ;; the name is padded on the left to ten, then a space, then the tag
    (is (equal "[I]" (subseq line 11 14)))
    (is (= 15 (search "hello" line)))))

;;; ---------------------------------------------------------------------------
;;; The timestamp
;;; ---------------------------------------------------------------------------

(test the-timestamp-is-rendered-from-the-template
  (console-exporter (list :show-time "yyyy"))
  (let ((line (render (a-message))))
    (is (= 4 (search "[I]" line)))
    (is (every #'digit-char-p (subseq line 0 4)))))

(test the-indent-counts-the-template-rather-than-what-it-renders
  ;; a `yy` template is two characters but renders four, and the original counts
  ;; the template, so the continuation indent follows the template's length
  (console-exporter (list :show-time "yy: "))
  (let* ((line (render (a-message :args (list (format nil "first~%second")))))
         (break (search (format nil "~%") line)))
    (is (= 8 (- (search "second" line) break 1)))))

;;; ---------------------------------------------------------------------------
;;; The delta
;;; ---------------------------------------------------------------------------

(test show-diff-appends-the-delta-from-the-message-before
  (console-exporter (list :show-diff t))
  ;; the first message is measured against the moment the exporter was built, so
  ;; only the second one's delta is knowable
  (render (a-message :ts 1000000))
  (is (search " +5s" (render (a-message :ts 1005000)))))

(test show-diff-is-off-until-a-caller-asks-for-it
  (console-exporter)
  (render (a-message :ts 1000000))
  (is (not (search " +" (render (a-message :ts 1005000))))))

;;; ---------------------------------------------------------------------------
;;; Clamping
;;; ---------------------------------------------------------------------------

(test max-length-clamps-every-line-of-the-body
  (console-exporter (list :max-length 5))
  (is (equal (format nil "[I] app hello...~%")
             (render (a-message :args (list "hello world")))))
  ;; the clamp is per line, so a second line is clamped on its own
  (is (equal (format nil "[I] app hello...~%    a lon...~%")
             (render (a-message :args (list (format nil "hello world~%a longer line")))))))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test the-exporter-registers-itself-on-the-context
  (let* ((ctx (console-context))
         (before (hash-table-count (logger-service-exporters (context-logger-service ctx))))
         (exporter (make-console-exporter ctx (list :show-time ""))))
    (let ((exporters (logger-service-exporters (context-logger-service ctx))))
      (is (= (1+ before) (hash-table-count exporters)))
      (is (loop for value being the hash-values of exporters thereis (eq value exporter))))))

(test the-plugin-registers-an-exporter-when-a-row-mounts-it
  (let* ((ctx (console-context))
         (before (hash-table-count (logger-service-exporters (context-logger-service ctx)))))
    (context-plugin ctx 'logger-console)
    (is (= (1+ before)
           (hash-table-count (logger-service-exporters (context-logger-service ctx)))))))
