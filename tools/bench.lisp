;;;; bench.lisp --- baseline timings for the harness's hot paths
;;;;
;;;;   HOME=$PWD/.scratch-home sbcl --non-interactive --load tools/bench.lisp
;;;;
;;;; Phase 0 of docs/native-roadmap.md: give the migration a number to compare
;;;; against before anything is rewritten.  Three paths, all in-process and
;;;; deterministic:
;;;;
;;;;   tool-dispatch      registry lookup -> scheduler -> executor -> result plumbing
;;;;   event-codec        ENCODE-EVENT / DECODE-EVENT round trip on a user message
;;;;   tool-result-codec  TOOL-RESULT-TO-PLIST / TOOL-RESULT-FROM-PLIST round trip
;;;;
;;;; JSONL append and the turn step need a session store and a fake provider;
;;;; they arrive with the replay fixtures in P2.  The output is one BENCH line
;;;; per case plus a HEADER line, which docs/bench-baseline.md quotes verbatim.

(cl:in-package #:cl-user)

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))
(asdf:load-system "eikonal.harness")

(defparameter *minimum-iterations* 1000
  "Lower bound; the harness scales up so a case runs long enough to time.")

(defparameter *target-ticks* (/ internal-time-units-per-second 2)
  "About half a second per case, so the millisecond clock is not the resolution.")

(defun %bench (name thunk)
  "Warm THUNK, size the run to ~*TARGET-TICKS*, then print one BENCH line.

The millisecond clock cannot time a sub-microsecond call, so the probe doubles
until it measures something before the real run is sized."
  (funcall thunk)
  (let ((probe 1000)
        (probe-ticks 0))
    (loop while (and (zerop probe-ticks) (< probe 1000000))
          do (let ((start (get-internal-real-time)))
               (loop repeat probe do (funcall thunk))
               (setf probe-ticks (- (get-internal-real-time) start)))
             (when (zerop probe-ticks)
               (setf probe (* probe 10))))
    (let* ((iterations
             (max *minimum-iterations*
                  (min 5000000
                       (if (plusp probe-ticks)
                           (ceiling (* probe *target-ticks*) probe-ticks)
                           *minimum-iterations*))))
           (start (get-internal-real-time))
           (ticks (progn (loop repeat iterations do (funcall thunk))
                         (- (get-internal-real-time) start)))
           (seconds (/ ticks internal-time-units-per-second))
           (per-call-us (* 1d6 (/ seconds iterations))))
      (format t "~&BENCH ~a iterations=~d total-ms=~,2f per-call-us=~,3f~%"
              name iterations (* 1000 seconds) per-call-us))))

(defun %tool-runtime-bench ()
  "Registry lookup -> scheduler -> executor -> result plumbing."
  (let* ((ctx (cordis:make-context))
         (registry
           (progn
             ;; The tool registry injects the prompt registry, so it mounts first.
             (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx)
             (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime ctx)
             (cordis:context-get
              ctx eikonal.harness.native.tools:+tool-runtime-service-name+)))
         (call-id 0))
    (eikonal.harness.native.tools:tool-runtime-set-executor
     registry (eikonal.harness.native.tools:make-native-tool-executor))
    (eikonal.harness.native.tools:tool-runtime-register
     registry ctx
     (eikonal.harness.native.tools:define-tool
      (list :name "bench_echo"
            :description "Answer the note it was given."
            :parameters (list "note" (list "type" "string"))
            :output (list :schema (list "type" "string")
                          :render (lambda (args value)
                                    (declare (ignore args))
                                    (vector (list :type :text :text value))))
            :execute (lambda (arguments exec)
                       (declare (ignore exec))
                       (nth-value 0
                                  (eikonal.harness.util.json:json-object-field
                                   arguments "note"))))))
    (lambda ()
      (eikonal.harness.native.tools:tool-runtime-execute
       registry
       (list :call-id (format nil "b~d" (incf call-id))
             :name "bench_echo"
             :arguments (list "note" "x")
             :signal (eikonal.harness.util.timeout:make-abort-signal))))))

(defun %event-bench ()
  (let* ((message (eikonal.harness.native.llm:make-user-message
                   (vector (list :type :text :text "benchmark event"))
                   (list :kind :user)))
         (event (eikonal.harness.native.session:make-user-message-event message)))
    (lambda ()
      (eikonal.harness.native.session:decode-event
       (eikonal.harness.native.session:encode-event event)))))

(defun %tool-result-bench ()
  (let ((view (eikonal.harness.native.tools:make-tool-result
               :content (vector (list :type :text :text "ok"))
               :is-error nil
               :value "ok"
               :value-present-p t)))
    (lambda ()
      (eikonal.harness.native.tools:tool-result-from-plist
       (eikonal.harness.native.tools:tool-result-to-plist view)))))

(format t "~&HEADER sbcl=~a date=~a clock-cases=~d~%"
        (lisp-implementation-version)
        (multiple-value-bind (s m h d mo y)
            (decode-universal-time (get-universal-time))
          (format nil "~4,'0d-~2,'0d-~2,'0dT~2,'0d:~2,'0d:~2,'0d" y mo d h m s))
        3)

(%bench "tool-dispatch" (%tool-runtime-bench))
(%bench "event-codec" (%event-bench))
(%bench "tool-result-codec" (%tool-result-bench))

(format t "~&DONE~%")
