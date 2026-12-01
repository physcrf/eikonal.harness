;;;; estimate.lisp --- the fixed-density heuristic token pricing
;;;;
;;;; Port of `token-meter/src/estimate.ts'.  One estimator is shared by the meter
;;;; service and the pure context-breakdown projection, so both surfaces price
;;;; identical content to identical numbers.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `JSON.stringify(x).length' is the JSON writer's length, of THIS port's spelling
;;;;     The original prices a block's structure by the length of its JSON
;;;;     spelling.  This port writes the block with EIKONAL.HARNESS.UTIL.JSON and counts its
;;;;     characters, but the spelling is not byte-identical to the original's: a
;;;;     plist key here is the kebab-case name of the field the original spells in
;;;;     camelCase, so a multi-word field costs one character more.  An image block
;;;;     therefore prices 40 here where the TypeScript-equivalent JSON prices 39.
;;;;     The estimator's arithmetic and its shape follow the original; the figure
;;;;     follows this port's own JSON, which is the only spelling it writes.
;;;;   `{ offloaded: _, ...reference }' is REMF
;;;;     An image block's structural price excludes its `offloaded' mark, exactly
;;;;     as the original's rest-destructuring does; REMF drops that one pair and
;;;;     keeps the remaining order.
;;;;   `Math.ceil(characters / 4)' is CL:CEILING
;;;;     Both operands are non-negative integers, where the two agree.

(in-package #:eikonal.harness.native.token-meter)

;;; ---------------------------------------------------------------------------
;;; The fixed densities
;;; ---------------------------------------------------------------------------

(defconstant +chars-per-token+ 4
  "Fixed text-density estimate used until exact tokenization is needed.")

(defconstant +block-overhead+ 4
  "Per-block structural overhead for JSON framing and type tags.")

(defconstant +role-overhead+ 4
  "Role-field framing overhead added to every priced message.")

;;; ---------------------------------------------------------------------------
;;; The estimator
;;; ---------------------------------------------------------------------------

(defun %json-length (value)
  "VALUE's JSON spelling length, the original's `JSON.stringify(value).length'."
  (length (json-stringify value)))

(defun estimate-structural-block (block)
  "The structural JSON price of one block outside the typed pricing arms.

An image's `offloaded' mark is dropped first, because route pricing owns the
placeholder and offloading does not change the reference-only heuristic."
  (if (eq (content-block-type block) :image)
      (let ((reference (copy-list block)))
        (remf reference :offloaded)
        (+ +block-overhead+ (ceiling (%json-length reference) +chars-per-token+)))
      (+ +block-overhead+ (ceiling (%json-length block) +chars-per-token+))))

(defun estimate-content (blocks)
  "Price BLOCKS recursively under the fixed density heuristic.

Unknown, merge-extended block types — and image references, whose request price
is route-owned — keep a conservative structural JSON price."
  (let ((tokens 0))
    (loop for block across blocks
          do (incf tokens
                   (case (content-block-type block)
                     ((:text :reasoning)
                      (+ (ceiling (length (getf block :text)) +chars-per-token+)
                         +block-overhead+))
                     (:tool-call
                      (+ (ceiling (length (getf block :name)) +chars-per-token+)
                         (ceiling (length (getf block :arguments)) +chars-per-token+)
                         +block-overhead+))
                     (:tool-result
                      (+ (estimate-content (getf block :content)) +block-overhead+))
                     (otherwise (estimate-structural-block block)))))
    tokens))

(defun estimate-system-message (message)
  "Price the rendered system prompt: text density plus role framing.

Adapters serialize the prompt as a plain string, not as typed content blocks, so
there is no per-block overhead.  A message with no content prices as zero, the
original's \"no system prompt\"."
  (let ((content (message-content message)))
    (if (zerop (length content))
        0
        (let ((characters 0))
          (loop for block across content
                do (incf characters
                         (if (eq (content-block-type block) :text)
                             (length (getf block :text))
                             (%json-length block))))
          (+ (ceiling characters +chars-per-token+) +role-overhead+)))))

(defun estimate-message (message)
  "Heuristically price one model-visible MESSAGE.

A system-role message prices through ESTIMATE-SYSTEM-MESSAGE; every other message
prices as its content plus role framing."
  (if (eq (message-role message) :system)
      (estimate-system-message message)
      (+ (estimate-content (message-content message)) +role-overhead+)))

(defun estimate-tools-tokens (header)
  "Price the tool-schema part of a canonical request envelope.

HEADER is the canonical envelope, or NIL before any request.  The system prompt is
a surface node, so the tools array is the envelope's only priced field."
  (let ((tools (and header (getf header :tools))))
    (if (or (null tools) (zerop (length tools)))
        0
        (+ (ceiling (%json-length tools) +chars-per-token+) +block-overhead+))))
