;;;; output.lisp --- the combined byte ledger for a program's outer output
;;;;
;;;; Port of `packages/ptc-runtime/ptc-runtime-node/src/output-ledger.ts' and the accounting
;;;; helpers of `output-json.ts': a run's logs, its completion value, and its failure
;;;; diagnostic share one byte cap, and the cap is measured the way the wire spells the text —
;;;; inside JSON quotes, with each escape counted.
;;;;
;;;; Differences from the original:
;;;;   A code point is measured from a Lisp character
;;;;     JavaScript strings are UTF-16 code units, so the original has a surrogate case.  A CL
;;;;     character is already a code point, so the same rule becomes "one character wider than
;;;;     a BMP unit measures 4 bytes".
;;;;   A value is measured after writing it
;;;;     The original walks a JSON value iteratively to avoid materializing it.  This port
;;;;     writes the value with its one JSON writer and measures the octets, which is the same
;;;;     number without a second walker.

(in-package #:eikonal.harness.ptc-runtime.ptc-runtime-node)

(defun %character-bytes (character)
  "Serialized bytes one CHARACTER contributes inside JSON quotes."
  (let ((code (char-code character)))
    (cond
      ;; Beyond the BMP: a surrogate pair, four bytes on the wire.
      ((> code #xFFFF) 4)
      ((or (char= character #\") (char= character #\\)) 2)
      ;; A lone surrogate has no UTF-8 form and is escaped.
      ((and (>= code #xD800) (<= code #xDFFF)) 6)
      ((< code #x20)
       (if (member character '(#\Backspace #\Tab #\Newline #\Page #\Return)) 2 6))
      (t (length (sb-ext:string-to-octets (string character) :external-format :utf-8))))))

(defun json-string-bytes-up-to (text max-bytes)
  "TEXT's serialized size when it fits MAX-BYTES, else NIL.

The caller passes a budget, not a cap on the text: this answers whether the *quoted* text fits,
which is what the ledger spends."
  (let ((total 2))
    (when (> total max-bytes)
      (return-from json-string-bytes-up-to nil))
    (loop for character across text
          do (incf total (%character-bytes character))
             (when (> total max-bytes)
               (return-from json-string-bytes-up-to nil)))
    total))

(defun truncate-json-string-bytes (text max-bytes)
  "The longest prefix of TEXT whose serialized size fits MAX-BYTES.

A multi-byte character is never split: half of one is not text, and the wire could not carry it."
  (let ((total 2)
        (end 0))
    (loop for character across text
          for width = (%character-bytes character)
          while (<= (+ total width) max-bytes)
          do (incf total width)
             (incf end))
    (subseq text 0 end)))

(defun json-value-bytes-up-to (value max-bytes)
  "VALUE's serialized size when it fits MAX-BYTES, else NIL."
  (let* ((text (eikonal.harness.util.json:json-stringify value))
         (bytes (length (sb-ext:string-to-octets text :external-format :utf-8))))
    (if (<= bytes max-bytes) bytes nil)))

;;; ---------------------------------------------------------------------------
;;; The ledger
;;;;

(defstruct (output-ledger (:constructor %make-output-ledger (max-bytes overflow-message)))
  (max-bytes 0 :read-only t)
  (overflow-message nil :read-only t)
  ;; The JSON serialization of the empty logs array, `[]'.
  (bytes 2)
  (entries 0)
  ;; The admitted entries, oldest first, and a pointer to the last cons so an admission is a
  ;; constant-time append.  `OUTPUT-LEDGER-LOGS' hands back a copy.
  (log '())
  (log-tail nil))

(defun make-output-ledger (&key max-bytes overflow-message)
  "A ledger shared by one run's logs, value, and diagnostic."
  (%make-output-ledger max-bytes overflow-message))

(defun output-ledger-admit (ledger text)
  "Admit TEXT as one log entry, answering whether it fit.

The ledger keeps the entries itself, oldest first, with a tail pointer: admitting is a constant-time
link of one cons.  The ordered list is built once, when a caller asks for it — the original
appended to the caller's array by copying it, which is quadratic in the number of log entries."
  (let* ((separator (if (plusp (output-ledger-entries ledger)) 1 0))
         (string-bytes (json-string-bytes-up-to
                        text (- (output-ledger-max-bytes ledger)
                                (output-ledger-bytes ledger) separator))))
    (if (null string-bytes)
        nil
        (let ((cell (list text)))
          (incf (output-ledger-bytes ledger) (+ string-bytes separator))
          (incf (output-ledger-entries ledger))
          (if (output-ledger-log ledger)
              (setf (cdr (output-ledger-log-tail ledger)) cell
                    (output-ledger-log-tail ledger) cell)
              (setf (output-ledger-log ledger) cell
                    (output-ledger-log-tail ledger) cell))
          t))))

(defun output-ledger-logs (ledger)
  "LEDGER's admitted entries, oldest first, as a fresh list."
  (copy-list (output-ledger-log ledger)))

(defun output-ledger-success (ledger &optional value value-p)
  "The successful result: LOGS and, when stated, VALUE — or the output-limit failure.

A completion value that does not fit is not truncated: a half-written program result would be
worse than saying the output was too large."
  (if (and value-p
           (null (json-value-bytes-up-to value (- (output-ledger-max-bytes ledger)
                                                  (output-ledger-bytes ledger)))))
      (output-ledger-limit ledger)
      (append (list :logs (output-ledger-logs ledger)) (when value-p (list :value value)))))

(defun output-ledger-failure (ledger message)
  "The failed result: LOGS and MESSAGE — unless the combined bytes already exceeded the cap.

Output-limit takes precedence: a program whose own output overflowed is reported as such, not as
whatever error it raised while printing."
  (if (null (json-string-bytes-up-to message (- (output-ledger-max-bytes ledger)
                                                (output-ledger-bytes ledger))))
      (output-ledger-limit ledger)
      (list :logs (output-ledger-logs ledger) :error (list :kind :output-limit :message message))))

(defun output-ledger-limit (ledger)
  "The output-limit failure, retaining as much of LOGS as fits beside the diagnostic.

The diagnostic is ASCII, so its serialized size is its length plus two quotes.  A log entry that
does not fit whole is retained as the longest prefix that does, and the loop stops there: the
entries after an oversized one would misrepresent the program's order."
  (let* ((full-message (or (output-ledger-overflow-message ledger)
                           (format nil "outer output exceeded ~a bytes"
                                   (output-ledger-max-bytes ledger))))
         (message-bytes (+ (length full-message) 2))
         (retained '())
         (retained-bytes 2)
         (log-budget (- (output-ledger-max-bytes ledger) message-bytes)))
    (loop for text in (output-ledger-logs ledger)
          for separator = (if (plusp (length retained)) 1 0)
          for available = (- log-budget retained-bytes separator)
          do (let ((string-bytes (json-string-bytes-up-to text available)))
               (cond
                 (string-bytes
                  (push text retained)
                  (incf retained-bytes (+ string-bytes separator)))
                 (t
                  (let* ((prefix (truncate-json-string-bytes text available))
                         (prefix-bytes (and (plusp (length prefix))
                                            (json-string-bytes-up-to prefix available))))
                    (when (and prefix-bytes (plusp (length prefix)))
                      (push prefix retained)
                      (incf retained-bytes (+ prefix-bytes separator))))
                  (return)))))
    (let ((message (truncate-json-string-bytes
                    full-message (- (output-ledger-max-bytes ledger) retained-bytes))))
      (list :logs (nreverse retained) :error (list :kind :output-limit :message message)))))
