;;;; bench-native.lisp --- P5 microbenchmarks for the type/performance tranche
;;;;
;;;;   HOME=$PWD/.scratch-home sbcl --non-interactive --load tools/bench-native.lisp
;;;;
;;;; The P5 exit needs numbers for the paths the type declarations touch, and a
;;;; gate that refuses a regression.  Nine deterministic, in-process cases:
;;;;
;;;;   event-dispatch-1/10/100  host context-emit with 1, 10, 100 listeners
;;;;   session-append+seq       session-append on a detached session; the seq
;;;;                            assignment is part of the measured call
;;;;   tool-lookup              tool-runtime-get over a 100-tool global registry
;;;;   tool-runtime-get         the same lookup through a child scope, which is
;;;;                            the layer-chain path VIEW rebuilds per call
;;;;   jsonl-encode             event-line on a committed user/message event
;;;;   tool-call-conversion     execution-from-plist / execution-to-plist
;;;;   message-conversion       decode-message / encode-message round trip
;;;;
;;;; Method: wall-clock loops, not sampling.  Each case is warmed once, probed
;;;; with a doubling loop until the clock measures something, then run for about
;;;; 0.5 s; the iteration count is sized from the probe.  The case runs three
;;;; times from a fresh fixture and the report keeps the median (plus min/max and
;;;; every run), so one noisy run cannot decide the gate.  sb-sprof was rejected
;;;; for the gate because its sampling interval cannot price a sub-microsecond
;;;; call; it is useful for attributing a regression once one is found, and the
;;;; commands are in docs/type-conventions.md.
;;;;
;;;; Budgets: per case, in microseconds per operation.  Defaults are generous
;;;; multiples of the P5 baseline so a normal machine does not flake; override
;;;; them when the checkout runs somewhere slower:
;;;;
;;;;   BENCH_BUDGET_SCALE=2.0           multiply every default budget
;;;;   BENCH_BUDGETS="session-append+seq=2.4;tool-lookup=80"
;;;;
;;;; The exit status is 0 only when every case's median is within its budget.
;;;; One HEADER line and one RESULT line per case make the output quotable.

(load (merge-pathnames "bootstrap.lisp" (directory-namestring *load-truename*)))
(in-package #:cl-user)

(asdf:load-system "eikonal.harness.native.session-persistence-jsonl")
;; RF1.3: the 20 testkit systems were merged into eikonal.harness.test-support
;; (RH1.2); the package names survived, the system names did not.
(asdf:load-system "eikonal.harness.test-support")

(defparameter *runs* 3
  "How many independent timed runs each case gets; the median is reported.")

(defparameter *target-seconds* 0.5d0
  "How long one timed run should take, so the real-time clock is not the limit.")

(defparameter *minimum-iterations* 1000)
(defparameter *maximum-iterations* 100000000)

(defparameter *budgets*
  '(("event-dispatch-1" . 0.22)
    ("event-dispatch-10" . 0.28)
    ("event-dispatch-100" . 0.84)
    ("session-append+seq" . 2.35)
    ("tool-lookup" . 2.9)
    ("tool-runtime-get" . 8.5)
    ("jsonl-encode" . 4.5)
    ("tool-call-conversion" . 3.0)
    ("event-decode" . 0.09)
    ("message-conversion" . 2.0))
  "Default per-case budgets in microseconds per operation.

Each is about 1.2-1.4x the P5 after-median on the reference machine.  The four
cases the tranche actually improved (dispatch-100, append+seq, tool-lookup, and
tool-runtime-get) are budgeted below their P5 before-median, so reverting the
improvement fails the gate rather than merely slowing it down.  BENCH_BUDGETS overrides individual entries and
BENCH_BUDGET_SCALE pads all of them for a slower machine.")

(defun %env (name)
  (let ((value (uiop:getenv name)))
    (and value (plusp (length value)) value)))

(defun %parse-continuous (text)
  (let ((value (ignore-errors (read-from-string text))))
    (and (realp value) (plusp value) (coerce value 'double-float))))

(defun %budgets ()
  "The effective budget alist: defaults, then the environment overrides."
  (let* ((scale (or (%parse-continuous (or (%env "BENCH_BUDGET_SCALE") "1"))
                    1d0))
         (budgets (mapcar (lambda (cell)
                            (cons (car cell) (* scale (cdr cell))))
                          *budgets*))
         (overrides (%env "BENCH_BUDGETS")))
    (when overrides
      (dolist (entry (uiop:split-string overrides :separator ";"))
        (let* ((pair (uiop:split-string entry :separator "="))
               (name (and pair (string-trim " " (first pair))))
               (value (and pair (%parse-continuous (string-trim " " (second pair))))))
          (when (and name value)
            (let ((cell (assoc name budgets :test #'string=)))
              (if cell
                  (setf (cdr cell) value)
                  (push (cons name value) budgets)))))))
    budgets))

(defun %now ()
  (get-internal-real-time))

(defun %seconds (ticks)
  (/ (coerce ticks 'double-float) internal-time-units-per-second))

(defun %run-once (thunk)
  "Time one calibrated run of THUNK, answering (VALUES US-PER-OP ITERATIONS).

One warmup call, then a doubling probe until it measures at least 10 ms (or the
probe cap is reached); the measured rate sizes the real run to TARGET-SECONDS."
  (funcall thunk)
  (let ((probe 1000)
        (probe-seconds 0d0))
    (loop
      (let ((start (%now)))
        (loop repeat probe do (funcall thunk))
        (setf probe-seconds (%seconds (- (%now) start))))
      (when (or (>= probe-seconds 0.01d0) (>= probe 1000000))
        (return))
      (setf probe (* 2 probe)))
    ;; A full collection after the probe makes every run start from the same
    ;; heap state; without it the append case's median moved by a third between
    ;; invocations because one run absorbed a nursery collection.
    (sb-ext:gc :full t)
    (let* ((iterations
             (max *minimum-iterations*
                  (min *maximum-iterations*
                       (if (plusp probe-seconds)
                           (ceiling (* probe (/ *target-seconds* probe-seconds)))
                           *minimum-iterations*))))
           (start (%now))
           (ignored (progn (loop repeat iterations do (funcall thunk)) nil))
           (seconds (%seconds (- (%now) start))))
      (declare (ignore ignored))
      (values (* 1d6 (/ seconds iterations)) iterations))))

(defun %median (values)
  (let ((sorted (sort (copy-list values) #'<)))
    (nth (floor (length sorted) 2) sorted)))

(defun %run-case (name factory)
  "Run NAME's thunk RUNS times from fresh fixtures; answer a result plist."
  (let ((rates '())
        (iterations '()))
    (dotimes (run *runs*)
      (multiple-value-bind (us iterations-count) (%run-once (funcall factory))
        (push us rates)
        (push iterations-count iterations)
        (format t "~&BENCH ~a run=~d us-per-op=~,4f iterations=~d~%"
                name (1+ run) us iterations-count)
        (finish-output)))
    (list :name name
          :rates (nreverse rates)
          :iterations (nreverse iterations)
          :median (%median rates))))

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun %dispatch-factory (listener-count)
  "A fresh host with LISTENER-COUNT no-op listeners on :bench/ping."
  (lambda ()
    (let ((host (host:make-context)))
      (dotimes (index listener-count)
        (declare (ignore index))
        (host:context-on host :bench/ping (lambda (&rest arguments)
                                            (declare (ignore arguments))
                                            nil)))
      (lambda () (host:context-emit host :bench/ping :payload)))))

(defun %append-factory ()
  "A fresh detached session; each call appends one small plugin event."
  (lambda ()
    (let ((session (eikonal.harness.native.session:session-create "bench-append")))
      (lambda ()
        (eikonal.harness.native.session:session-append
         session :plugin/bench (list :i 1 :note "x"))))))

(defun %event-decode-factory ()
  "One typed step/start event plist; each call decodes it into its class."
  (let ((plist (list :type :step/start :seq 1 :time 2
                     :data (list :turn 1 :step 2))))
    (lambda ()
      (lambda ()
        (eikonal.harness.native.session:decode-event plist)))))

(defun %make-bench-tool (index)
  (eikonal.harness.native.tools:define-tool
   (list :name (format nil "bench_~d" index)
         :description (format nil "Benchmark tool ~d." index)
         :parameters (list "note" (list "type" "string"))
         :output (list :schema (list "type" "string")
                       :render (lambda (args value)
                                 (declare (ignore args))
                                 (vector (list :type :text :text value))))
         :execute (lambda (arguments execution)
                    (declare (ignore arguments execution))
                    "ok"))))

(defun %tool-lookup-factory ()
  "A fresh registry with 100 global tools; lookup hits the middle of the table."
  (lambda ()
    (let* ((ctx (host:make-context))
           (prompts
             (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx))
           (registry
             (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime
              ctx)))
      (declare (ignore prompts))
      (dotimes (index 100)
        (eikonal.harness.native.tools:tool-runtime-register
         registry ctx (%make-bench-tool index)))
      (lambda ()
        (eikonal.harness.native.tools:tool-runtime-get registry "bench_50")))))

(defun %jsonl-factory ()
  "A committed user/message event, encoded the way the JSONL writer encodes it."
  (lambda ()
    (let* ((session (eikonal.harness.native.session:session-create "bench-jsonl"))
           (message
             (eikonal.harness.native.llm:make-user-message
              (vector (list :type :text :text "benchmark event"))
              (list :kind :user)))
           (event
             (eikonal.harness.native.session:session-append
              session
              (eikonal.harness.native.session:make-user-message-event
               message :surface-op :append))))
      (lambda ()
        (eikonal.harness.native.session-persistence-jsonl:event-line event)))))

(defun %scoped-tool-lookup-factory ()
  "A fresh 100-tool global registry plus a child scope that shadows one name.

The lookup names the shadowed global through the child scope's key, so VIEW
walks the global layer and the child layer on every call.  This is the
tool-runtime-get path the P5 checklist expects a measured fix on."
  (lambda ()
    (let* ((ctx (host:make-context))
           (prompts
             (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt ctx))
           (registry
             (eikonal.harness.test-support.tools-testkit:mount-native-tool-runtime
              ctx)))
      (declare (ignore prompts))
      (dotimes (index 100)
        (eikonal.harness.native.tools:tool-runtime-register
         registry ctx (%make-bench-tool index)))
      (let ((scope (eikonal.harness.core.scope:create-scope ctx :bench-scope)))
        (eikonal.harness.native.tools:tool-runtime-register
         registry (eikonal.harness.core.scope:scope-ctx scope) (%make-bench-tool 50))
        (eikonal.harness.native.tools:tool-runtime-register
         registry (eikonal.harness.core.scope:scope-ctx scope) (%make-bench-tool 100)))
      (lambda ()
        (eikonal.harness.native.tools:tool-runtime-get
         registry "bench_50" :bench-scope)))))

(defun %tool-call-factory ()
  "One wire tool-call plist; each call decodes it and re-encodes the execution."
  (lambda ()
    (let ((plist (list :token :bench-token
                       :call-id "bench-call"
                       :root-call-id "bench-call"
                       :name "bench_0"
                       :retryable nil
                       :signal nil
                       :arguments (list :note "x")
                       :defer-context (lambda () nil)
                       :conclude-turn (lambda () nil))))
      (lambda ()
        (eikonal.harness.native.tools:execution-to-plist
         (eikonal.harness.native.tools:execution-from-plist plist))))))

(defun %message-factory ()
  "One assistant wire message; each call reads it into the typed view and back."
  (lambda ()
    (let ((plist (list :id "bench-message"
                       :role :assistant
                       :content (vector (list :type :text :text "benchmark event")
                                        (list :type :tool-call :id "bench-call"
                                              :name "bench_0" :arguments "{}"))
                       :source (list :kind :model
                                     :provider "deepseek"
                                     :model "chat"))))
      (lambda ()
        (eikonal.harness.native.llm:encode-message
         (eikonal.harness.native.llm:decode-message plist))))))

;;; ---------------------------------------------------------------------------
;;; Report
;;; ---------------------------------------------------------------------------

(defun %header ()
  (format t "~&HEADER sbcl=~a date=~a runs=~d target-ms=~d gc=full budgets=~a~%"
          (lisp-implementation-version)
          (multiple-value-bind (second minute hour day month year)
              (decode-universal-time (get-universal-time))
            (format nil "~4,'0d-~2,'0d-~2,'0dT~2,'0d:~2,'0d:~2,'0d"
                    year month day hour minute second))
          *runs*
          (round (* 1000 *target-seconds*))
          (or (%env "BENCH_BUDGETS") "defaults"))
  (format t "~&MACHINE ~a~%" (machine-type))
  (finish-output))

(defun %main ()
  (%header)
  (let* ((budgets (%budgets))
         (cases (list (cons "event-dispatch-1" (%dispatch-factory 1))
                      (cons "event-dispatch-10" (%dispatch-factory 10))
                      (cons "event-dispatch-100" (%dispatch-factory 100))
                      (cons "session-append+seq" (%append-factory))
                      (cons "tool-lookup" (%tool-lookup-factory))
                      (cons "tool-runtime-get" (%scoped-tool-lookup-factory))
                      (cons "jsonl-encode" (%jsonl-factory))
                      (cons "tool-call-conversion" (%tool-call-factory))
                      (cons "event-decode" (%event-decode-factory))
                      (cons "message-conversion" (%message-factory))))
         (failures '()))
    (dolist (case cases)
      (let* ((name (car case))
             (result (%run-case name (cdr case)))
             (rates (getf result :rates))
             (median (getf result :median))
             (budget (cdr (assoc name budgets :test #'string=))))
        (format t "~&RESULT ~a median-us=~,4f min-us=~,4f max-us=~,4f budget-us=~,3f status=~a~%"
                name median (reduce #'min rates) (reduce #'max rates)
                (or budget 0d0)
                (if (and budget (<= median budget)) "ok" "over"))
        (unless (and budget (<= median budget))
          (push name failures))
        (finish-output)))
    (if failures
        (progn
          (format t "~&BENCH-FAILED over-budget=~{~a~^,~}~%" (nreverse failures))
          (finish-output)
          (uiop:quit 1))
        (progn
          (format t "~&BENCH-OK cases=~d~%" (length cases))
          (finish-output)
          (uiop:quit 0)))))

(%main)
