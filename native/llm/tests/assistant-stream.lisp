;;;; assistant-stream.lisp --- the compact attempt stream and its readers

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

(defun timed (time chunk)
  "One chunk paired with its timestamp."
  (list :time time :chunk chunk))

(defun raw (time chunk)
  "A raw record holding CHUNK at TIME."
  (list :type :chunk :time time :chunk chunk))

(defun text-run (time0 dt texts &optional (index 0))
  (list :type :text-chunks :time0 time0 :index index
        :dt (coerce dt 'vector) :texts (coerce texts 'vector)))

(defun reasoning-run (time0 dt texts &optional (index 0))
  (list :type :reasoning-chunks :time0 time0 :index index
        :dt (coerce dt 'vector) :texts (coerce texts 'vector)))

(defun tool-run (time0 dt args &optional name)
  "A tool-call run, carrying :NAME only when NAME is given."
  (let ((record (list :type :tool-call-chunks :time0 time0 :index 0
                      :dt (coerce dt 'vector) :id "call")))
    (when name
      (setf record (append record (list :name name))))
    (append record (list :args (coerce args 'vector)))))

(defun accumulate (chunks)
  "A fresh accumulator holding the timed CHUNKS, in order."
  (let ((accumulator (make-assistant-stream-accumulator)))
    (loop for chunk across chunks do (accumulator-push accumulator chunk))
    accumulator))

;;; ---------------------------------------------------------------------------
;;; Compaction
;;; ---------------------------------------------------------------------------

(test the-accumulator-keeps-delta-boundaries-and-timestamps
  (let* ((chunks (vector
                  (timed 1000 (list :type :text-delta :index 0 :text "hel"))
                  (timed 1006 (list :type :text-delta :index 0 :text "lo"))
                  (timed 1008 (list :type :tool-call-delta :index 1 :id "call-1"
                                    :name "run_code" :arguments-delta "{"))
                  (timed 1011 (list :type :tool-call-delta :index 1 :id "call-1"
                                    :name "run_code" :arguments-delta "}"))
                  (timed 1020 (list :type :finish :reason (list :kind :stop)))))
         (stream (accumulator-snapshot (accumulate chunks))))
    (is (same (vector
                (list :type :text-chunks :time0 1000 :index 0
                      :dt (vector 6) :texts (vector "hel" "lo"))
                (list :type :tool-call-chunks :time0 1008 :index 1
                      :dt (vector 3) :id "call-1" :name "run_code" :args (vector "{" "}"))
                (raw 1020 (list :type :finish :reason (list :kind :stop))))
               stream))
    (is (same chunks (expand-assistant-stream stream)))))

(test a-snapshot-detaches-earlier-compact-views
  (let* ((usage (list :input-tokens 3 :output-tokens 2))
         (accumulator (make-assistant-stream-accumulator)))
    (accumulator-push accumulator (timed 10 (list :type :text-delta :index 0 :text "a")))
    (accumulator-push accumulator (timed 11 (list :type :usage :usage usage)))
    ;; the caller keeps mutating its own plist after admitting it
    (setf (getf usage :input-tokens) 99)
    (let ((first (accumulator-snapshot accumulator)))
      (accumulator-push accumulator (timed 12 (list :type :text-delta :index 0 :text "b")))
      (let ((second (accumulator-snapshot accumulator)))
        (is (same (vector (timed 10 (list :type :text-delta :index 0 :text "a"))
                           (timed 11 (list :type :usage
                                           :usage (list :input-tokens 3 :output-tokens 2))))
                   (expand-assistant-stream first)))
        (is (= 3 (length (expand-assistant-stream second))))))))

(test expanding-detaches-raw-records
  (let* ((usage (list :input-tokens 3 :output-tokens 2))
         (expanded (expand-assistant-stream
                    (vector (raw 10 (list :type :usage :usage usage))))))
    (setf (getf usage :input-tokens) 99)
    (is (same (vector (timed 10 (list :type :usage
                                       :usage (list :input-tokens 3 :output-tokens 2))))
               expanded))))

(test incompatible-delta-runs-stay-separate
  (let* ((chunks (vector
                  (timed 1 (list :type :reasoning-delta :index 0 :text "r1"))
                  (timed 2 (list :type :reasoning-delta :index 0 :text "r2"))
                  (timed 3 (list :type :text-delta :index 0 :text "a"))
                  (timed 4 (list :type :text-delta :index 1 :text "b"))
                  (timed 5 (list :type :tool-call-delta :index 0 :id "one"
                                 :arguments-delta "{"))
                  (timed 6 (list :type :tool-call-delta :index 0 :id "one"
                                 :arguments-delta "}"))
                  (timed 7 (list :type :tool-call-delta :index 0 :id "one"
                                 :name "read" :arguments-delta ""))
                  (timed 8 (list :type :tool-call-delta :index 1 :id "two"
                                 :name "read" :arguments-delta "x"))
                  (timed 9007199254740991 (list :type :text-delta :index 1 :text "far"))
                  (timed -9007199254740991 (list :type :text-delta :index 1 :text "apart"))))
         (stream (accumulator-snapshot (accumulate chunks))))
    (is (same chunks (expand-assistant-stream stream)))
    ;; The name-bearing delta starts a run of its own, and the last two text
    ;; deltas cannot share one because their gap is unrecordable.
    (is (same '(:reasoning-chunks :text-chunks :text-chunks
                 :tool-call-chunks :tool-call-chunks :tool-call-chunks
                 :text-chunks :text-chunks)
               (loop for record across stream collect (record-type record))))))

(test rejects-unsafe-values-while-preserving-degenerate-identities
  (let ((accumulator (make-assistant-stream-accumulator))
        (stop (list :type :finish :reason :kind :stop)))
    (is (search "safe integer"
                (error-text (lambda () (accumulator-push accumulator (timed 0.5 stop))))))
    (is (search "JSON-serializable"
                (error-text (lambda () (accumulator-push
                                        accumulator
                                        (timed 1 (list :type :future
                                                       :callback (lambda () nil))))))))
    (is (search "index"
                (error-text (lambda () (accumulator-push
                                        accumulator
                                        (timed 1 (list :type :text-delta :index -1
                                                       :text "bad")))))))
    (is (search "text must be a string"
                (error-text (lambda () (accumulator-push
                                        accumulator
                                        (timed 1 (list :type :text-delta :index 0
                                                       :text 1)))))))
    ;; An empty id and an empty name cannot be packed, so they are kept raw.
    (is (same "" (stream-chunk-id
                   (getf (accumulator-push
                          accumulator
                          (timed 1 (list :type :tool-call-delta :index 0 :id ""
                                         :arguments-delta "{}")))
                         :chunk))))
    (is (same "" (stream-chunk-name
                   (getf (accumulator-push
                          accumulator
                          (timed 1 (list :type :tool-call-delta :index 0 :id "call"
                                         :name "" :arguments-delta "{}")))
                         :chunk))))
    (is (search "id must be a string"
                (error-text (lambda () (accumulator-push
                                        accumulator
                                        (timed 1 (list :type :tool-call-delta :index 0
                                                       :id 1 :arguments-delta "{}")))))))
    (is (search "name must be a string"
                (error-text (lambda () (accumulator-push
                                        accumulator
                                        (timed 1 (list :type :tool-call-delta :index 0
                                                       :id "call" :name 1
                                                       :arguments-delta "{}")))))))
    (is (search "argumentsDelta must be a string"
                (error-text (lambda () (accumulator-push
                                        accumulator
                                        (timed 1 (list :type :tool-call-delta :index 0
                                                       :id "call" :arguments-delta 1)))))))
    (is (search "unreachable variant in AssistantStreamAccumulator.push"
                (error-text (lambda () (accumulator-push accumulator (timed 1 (list :type :future)))))))
    (is (same (vector
                (raw 1 (list :type :tool-call-delta :index 0 :id "" :arguments-delta "{}"))
                (raw 1 (list :type :tool-call-delta :index 0 :id "call" :name ""
                             :arguments-delta "{}")))
               (accumulator-snapshot accumulator)))
    (is (same (vector
               (timed 1 (list :type :tool-call-delta :index 0 :id "" :arguments-delta "{}"))
               (timed 1 (list :type :tool-call-delta :index 0 :id "call" :name ""
                              :arguments-delta "{}")))
              (expand-assistant-stream (accumulator-snapshot accumulator))))))

(test expanding-rejects-every-malformed-record
  (dolist (case (list
                 (cons nil "must be an object")
                 (cons (vector) "must be an object")
                 (cons (list :type :future) "Unsupported")
                 (cons (list :type :text-chunks :time0 1 :index 0 :dt (vector)
                             :texts (vector)) "non-empty")
                 (cons (list :type :reasoning-chunks :time0 1 :index 0 :dt (vector)
                             :texts (vector 1)) "string array")
                 (cons (list :type :text-chunks :time0 0.5 :index 0 :dt (vector)
                             :texts (vector "a")) "safe integer")
                 (cons (list :type :text-chunks :time0 1 :index -1 :dt (vector)
                             :texts (vector "a")) "index")
                 (cons (list :type :text-chunks :time0 1 :index 0 :dt (vector 0.5)
                             :texts (vector "a" "b")) "dt")
                 (cons (list :type :text-chunks :time0 1 :index 0 :dt (vector 1)
                             :texts (vector "a")) "dt length")
                 (cons (list :type :text-chunks :time0 9007199254740991 :index 0
                             :dt (vector 1) :texts (vector "a" "b")) "member times")
                 (cons (list :type :tool-call-chunks :time0 1 :index 0 :id ""
                             :dt (vector) :args (vector "a")) "id")
                 (cons (list :type :tool-call-chunks :time0 1 :index 0 :id "id"
                             :name "" :dt (vector) :args (vector "a")) "name")
                 (cons (list :type :tool-call-chunks :time0 1 :index 0 :id "id"
                             :dt (vector) :args (vector)) "non-empty")
                 (cons (list :type :tool-call-chunks :time0 1 :index 0 :id "id"
                             :dt (vector) :args (vector 1)) "string array")
                 (cons (list :type :chunk :time 0.5
                             :chunk (list :type :finish :reason (list :kind :stop)))
                       "safe integer")
                 (cons (list :type :chunk :time 1 :chunk nil) "lossless JSON object")
                 (cons (list :type :chunk :time 1 :chunk (vector)) "lossless JSON object")
                 (cons (list :type :chunk :time 1
                             :chunk (list :type :future :bad (lambda () nil)))
                       "lossless JSON object")
                 (cons (list :type :text-chunks :time0 1 :index 0 :dt (vector)
                             :texts (vector "a") :extra t) "exactly")
                 (cons (list :type :chunk :time 1
                             :chunk (list :type :finish :reason (list :kind :stop))
                             :extra t) "exactly")))
    (let ((text (error-text (lambda () (expand-assistant-stream (vector (car case)))))))
      (is (and text (not (null (search (cdr case) text))))
          (format nil "~s should report ~s, got ~s" (car case) (cdr case) text)))))

;;; ---------------------------------------------------------------------------
;;; Chunk classification
;;; ---------------------------------------------------------------------------

(test recognizes-the-first-token
  (is (is-token-delta (list :type :text-delta :index 0 :text " ")))
  (is (not (is-token-delta (list :type :text-delta :index 0 :text ""))))
  (is (is-token-delta (list :type :reasoning-delta :index 0 :text "r")))
  (is (not (is-token-delta (list :type :reasoning-delta :index 0 :text ""))))
  (is (is-token-delta (list :type :tool-call-delta :index 0 :id "c" :arguments-delta "{")))
  (is (not (is-token-delta (list :type :tool-call-delta :index 0 :id "c" :arguments-delta ""))))
  (is (is-token-delta (list :type :tool-call-delta :index 0 :id "c" :name "read"
                            :arguments-delta "")))
  ;; a name-bearing delta is a token even when the name is empty
  (is (is-token-delta (list :type :tool-call-delta :index 0 :id "c" :name ""
                            :arguments-delta "")))
  (is (not (is-token-delta (list :type :block-start :index 0 :block-type :text))))
  (is (not (is-token-delta (list :type :block-end :index 0
                                 :block (list :type :text :text "x")))))
  (is (not (is-token-delta (list :type :usage :usage (list :input-tokens 1
                                                           :output-tokens 1)))))
  (is (not (is-token-delta (list :type :finish :reason (list :kind :stop))))))

(test classifies-reader-visible-chunks
  (is (not (is-visible-chunk (list :type :text-delta :index 0 :text (format nil " ~C~%" #\Tab)))))
  (is (is-visible-chunk (list :type :text-delta :index 0 :text " x")))
  ;; a non-breaking space is whitespace to JavaScript, so it is invisible
  (is (not (is-visible-chunk (list :type :reasoning-delta :index 0
                                   :text (string (code-char #xa0))))))
  (is (is-visible-chunk (list :type :reasoning-delta :index 0 :text "r")))
  (dolist (tag '(:text :reasoning :tool-call))
    (is (not (is-visible-chunk (list :type :block-start :index 0 :block-type tag)))))
  (is (is-visible-chunk (list :type :block-start :index 0 :block-type :image)))
  (is (not (is-visible-chunk (list :type :block-end :index 0
                                   :block (list :type :text :text "  ")))))
  (is (is-visible-chunk (list :type :block-end :index 0
                              :block (list :type :reasoning :text "why"))))
  (is (not (is-visible-chunk (list :type :block-end :index 0
                                   :block (list :type :tool-call :id "c" :name "read"
                                                :arguments "{}")))))
  (is (is-visible-chunk (list :type :block-end :index 0
                              :block (list :type :image :attachment (list)))))
  (is (not (is-visible-chunk (list :type :tool-call-delta :index 0 :id "c" :name "read"
                                   :arguments-delta "{}"))))
  (is (not (is-visible-chunk (list :type :usage :usage (list :input-tokens 1
                                                             :output-tokens 1)))))
  (is (not (is-visible-chunk (list :type :finish :reason (list :kind :stop))))))

(test counts-visible-text-only-from-text
  (is (chunk-has-visible-text (list :type :text-delta :index 0 :text "a")))
  (is (not (chunk-has-visible-text (list :type :text-delta :index 0 :text (format nil "~C~%" #\Return)))))
  (is (not (chunk-has-visible-text (list :type :reasoning-delta :index 0 :text "a"))))
  (is (chunk-has-visible-text (list :type :block-end :index 0
                                    :block (list :type :text :text " a "))))
  (is (not (chunk-has-visible-text (list :type :block-end :index 0
                                         :block (list :type :text :text " ")))))
  (is (not (chunk-has-visible-text (list :type :block-end :index 0
                                         :block (list :type :reasoning :text "a")))))
  (is (not (chunk-has-visible-text (list :type :block-start :index 0 :block-type :text))))
  (is (not (chunk-has-visible-text (list :type :finish :reason (list :kind :stop))))))

;;; ---------------------------------------------------------------------------
;;; Packed run boundaries
;;; ---------------------------------------------------------------------------

(test reconstructs-the-first-token-member-time
  (is (= 1002 (run-first-token-time (text-run 1000 '(5 -3 10) '("" "" "x" "y")))))
  (is (= 1000 (run-first-token-time (text-run 1000 '(5) '("a" "b")))))
  (is (null (run-first-token-time (reasoning-run 7 '(1 1) '("" "" "")))))
  (is (= 54 (run-first-token-time (tool-run 50 '(2 2) '("" "" "{")))))
  (is (null (run-first-token-time (tool-run 50 '(2) '("" "")))))
  ;; a name-bearing run starts at its first member, whatever the fragments hold
  (is (= 50 (run-first-token-time (tool-run 50 '(2) '("" "") "read")))))

(test reconstructs-the-first-visible-member-time
  (is (= 1007 (run-first-visible-time
               (text-run 1000 '(5 1 1)
                         (list "" "   " (format nil "~C" #\Tab) "answer")))))
  (is (= 23 (run-first-visible-time (reasoning-run 20 '(3) '(" " "think")))))
  (is (null (run-first-visible-time
             (text-run 20 '(3) (list " " (format nil "~%"))))))
  ;; a tool-call run has no visible member at all
  (is (null (run-first-visible-time (tool-run 20 '(3) '("{\"x\":" "1}") "read")))))

(test a-run-scan-stops-at-the-first-qualifying-member
  ;; The scan's early exit, read through the fragment predicate: only the
  ;; fragments up to and including the qualifying one are examined.
  (let ((seen '()))
    (is (= 1 (eikonal.harness.native.llm::%first-run-member-time
              (text-run 0 '(1 1 1) '("" "x" "unread"))
              (lambda (fragment) (push fragment seen) (plusp (length fragment))))))
    ;; SEEN is built by pushing, so it reads newest first
    (is (same '("x" "") seen)))
  (let ((seen '()))
    (is (= 2 (eikonal.harness.native.llm::%first-run-member-time
              (reasoning-run 0 '(1 1 1) '(" " " " "v" "unread"))
              (lambda (fragment)
                (push fragment seen)
                (eikonal.harness.native.llm::%has-non-whitespace fragment)))))
    (is (same '("v" " " " ") seen))))

;;; ---------------------------------------------------------------------------
;;; Whole-stream readers
;;; ---------------------------------------------------------------------------

(defparameter +usage+ (list :input-tokens 10 :output-tokens 4))
(defparameter +later-usage+ (list :input-tokens 10 :output-tokens 9))

(defun sample-stream ()
  (vector (raw 100 (list :type :block-start :index 0 :block-type :reasoning))
          (reasoning-run 101 '(2 2) '("" " " "think"))
          (raw 106 (list :type :block-end :index 0
                         :block (list :type :reasoning :text " think")))
          (raw 107 (list :type :block-start :index 1 :block-type :text))
          (text-run 108 '(1 1) (list (format nil "~%") "ans" "wer") 1)
          (raw 111 (list :type :block-end :index 1
                         :block (list :type :text :text (format nil "~%answer"))))
          (raw 112 (list :type :usage :usage +usage+))
          (raw 113 (list :type :usage :usage +later-usage+))
          (raw 114 (list :type :finish :reason (list :kind :stop)))))

(test answers-the-reader-questions-from-records
  (let ((stream (sample-stream)))
    (is (= 103 (assistant-stream-first-token-time stream)))
    (is (assistant-stream-has-visible-content stream))
    (is (assistant-stream-has-visible-text stream))
    (is (eq +later-usage+ (stream-chunk-usage (last-assistant-stream-chunk stream :usage))))
    (is (same (list :type :finish :reason (list :kind :stop))
               (last-assistant-stream-chunk stream :finish)))
    (is (same (list :type :block-start :index 1 :block-type :text)
               (last-assistant-stream-chunk stream :block-start)))
    (is (same '(0 1) (loop for chunk across (assistant-stream-chunks stream :block-end)
                           collect (stream-chunk-index chunk))))
    (is (same (vector (list :input-tokens 10 :output-tokens 4)
                      (list :input-tokens 10 :output-tokens 9))
              (coerce (loop for chunk across (assistant-stream-chunks stream :usage)
                            collect (stream-chunk-usage chunk))
                      'vector)))
    (is (same (format nil "~%answer") (join-assistant-stream-text stream)))))

(defun silent-stream ()
  (vector (raw 1 (list :type :block-start :index 0 :block-type :tool-call))
          (tool-run 2 '(1) '("" "") "read")
          (raw 4 (list :type :block-end :index 0
                       :block (list :type :tool-call :id "call" :name "read"
                                    :arguments "")))
          (text-run 5 '(1) (list " " (format nil "~C" #\Tab)) 1)
          (reasoning-run 7 '() '("  ") 2)
          (raw 8 (list :type :block-end :index 1
                       :block (list :type :text :text (format nil " ~C" #\Tab))))))

(test reports-absence-on-empty-blank-and-tool-call-only-streams
  (let ((silent (silent-stream)))
    (is (null (assistant-stream-first-token-time (vector))))
    (is (= 2 (assistant-stream-first-token-time silent)))
    (is (not (assistant-stream-has-visible-content (vector))))
    (is (not (assistant-stream-has-visible-content silent)))
    (is (not (assistant-stream-has-visible-text (vector))))
    (is (not (assistant-stream-has-visible-text silent)))
    (is (null (last-assistant-stream-chunk silent :usage)))
    (is (null (last-assistant-stream-chunk (vector) :finish)))
    (is (= 0 (length (assistant-stream-chunks silent :usage))))
    (is (same (format nil " ~C" #\Tab) (join-assistant-stream-text silent)))
    (is (same "" (join-assistant-stream-text (vector))))))

(test reads-raw-text-and-degenerate-tool-call-deltas
  (let* ((degenerate (vector
                      (raw 1 (list :type :tool-call-delta :index 0 :id ""
                                   :arguments-delta ""))
                      (raw 2 (list :type :tool-call-delta :index 0 :id "call"
                                   :name "" :arguments-delta ""))
                      (raw 3 (list :type :text-delta :index 1 :text " "))
                      (raw 4 (list :type :text-delta :index 1 :text "raw"))))
         (head (subseq degenerate 0 3)))
    (is (= 2 (assistant-stream-first-token-time degenerate)))
    (is (assistant-stream-has-visible-content degenerate))
    (is (not (assistant-stream-has-visible-content head)))
    (is (assistant-stream-has-visible-text degenerate))
    (is (not (assistant-stream-has-visible-text head)))
    (is (same " raw" (join-assistant-stream-text degenerate)))))

(test the-readers-stop-at-the-first-qualifying-record
  ;; 42 is the unreachable sentinel: reading a record's type off it signals, so a
  ;; reader that reaches it fails rather than quietly continuing.
  (is (= 5 (assistant-stream-first-token-time (vector (text-run 5 '() '("x")) 42))))
  (is (= 6 (assistant-stream-first-token-time
            (vector (raw 6 (list :type :tool-call-delta :index 0 :id "call" :name ""
                                 :arguments-delta ""))
                    42))))
  (is (assistant-stream-has-visible-content
       (vector (raw 1 (list :type :block-start :index 0 :block-type :image)) 42)))
  (is (assistant-stream-has-visible-content (vector (reasoning-run 1 '() '("r")) 42)))
  (is (assistant-stream-has-visible-text (vector (text-run 1 '() '("t")) 42)))
  (is (assistant-stream-has-visible-text
       (vector (raw 1 (list :type :block-end :index 0
                            :block (list :type :text :text "t")))
               42)))
  (is (eq :finish (stream-chunk-type
                   (last-assistant-stream-chunk
                    (vector 42 (raw 9 (list :type :finish :reason (list :kind :stop))))
                    :finish)))))

;;; ---------------------------------------------------------------------------
;;; Feeding an assembler
;;; ---------------------------------------------------------------------------

(test assembling-a-compact-stream-matches-the-expanded-members
  (let* ((chunks (vector
                  (list :type :block-start :index 0 :block-type :reasoning)
                  (list :type :reasoning-delta :index 0 :text "th")
                  (list :type :reasoning-delta :index 0 :text "ink")
                  (list :type :block-end :index 0
                        :block (list :type :reasoning :text "think"))
                  (list :type :text-delta :index 1 :text "an")
                  (list :type :text-delta :index 1 :text "swer")
                  (list :type :tool-call-delta :index 2 :id "call-1" :name "read"
                        :arguments-delta "")
                  (list :type :tool-call-delta :index 2 :id "call-1"
                        :arguments-delta "{\"path\":")
                  (list :type :tool-call-delta :index 2 :id "call-1"
                        :arguments-delta "\"a\"}")
                  (list :type :tool-call-delta :index 3 :id "" :arguments-delta "{}")
                  (list :type :usage :usage (list :input-tokens 3 :output-tokens 2))
                  (list :type :finish :reason (list :kind :tool-calls)
                        :replay-state (list :response (list :id "r")))))
         (stream (accumulator-snapshot
                  (accumulate (coerce (loop for index from 0 below (length chunks)
                                            collect (timed (+ 1000 index) (aref chunks index)))
                                      'vector)))))
    (is (= 4 (count-if (lambda (record) (not (eq (record-type record) :chunk))) stream)))
    (let ((expanded (make-block-assembler)))
      (loop for member across (expand-assistant-stream stream)
            do (assembler-push expanded (record-chunk member)))
      (let ((assembled (assemble-assistant-stream stream)))
        (is (same (assembler-blocks expanded) (assembler-blocks assembled)))
        (is (same '(:reasoning :text :tool-call :tool-call)
                   (loop for block across (assembler-blocks assembled)
                         collect (content-block-type block))))
        (is (same (list :input-tokens 3 :output-tokens 2) (assembler-usage assembled)))
        (is (same (list :kind :tool-calls) (assembler-finish assembled)))
        (is (same (assembler-replay-state expanded) (assembler-replay-state assembled)))))
    (let ((reused (make-block-assembler)))
      (is (eq reused (assemble-assistant-stream (vector) reused)))
      (is (= 0 (length (assembler-blocks reused)))))
    (is (search "unreachable variant in assembleAssistantStream"
                (error-text (lambda ()
                              (assemble-assistant-stream (vector (list :type :future)))))))))
