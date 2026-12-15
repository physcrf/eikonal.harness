;;;; estimate.lisp --- the calibrated content-aware token pricing
;;;;
;;;; Port of `token-meter/src/estimate.ts', with its fixed four-characters-per-token
;;;; density replaced by densities measured against real DeepSeek provider usage.
;;;; One estimator is shared by the meter service, the pure context-breakdown
;;;; projection, and the spill and pruner consumers, so every surface prices
;;;; identical content to identical numbers.
;;;;
;;;; Units, because the estimator prices three different things:
;;;;
;;;;   text content          ESTIMATE-TEXT-TOKENS prices one string: CJK characters,
;;;;                         Latin words, long dense ASCII runs (hashes and other
;;;;                         unbroken identifiers), punctuation, and CJK/Latin script
;;;;                         switches carry separate calibrated weights.  The weights
;;;;                         were fitted to the `:text', `:json', `:code' and
;;;;                         mixed-script samples in `fixtures/token-calibration.sexp'.
;;;;   block framing         each text or structural block adds +BLOCK-OVERHEAD+, and
;;;;                         a tool-call block adds its own calibrated call framing.
;;;;                         A message adds +ROLE-OVERHEAD+; a system prompt adds
;;;;                         +SYSTEM-ROLE-OVERHEAD+ (system prompts are one top-level
;;;;                         string on both wire protocols, not JSON content blocks).
;;;;   request envelope      ESTIMATE-TOOLS-TOKENS prices the tool-schema array.
;;;;                         Provider usage shows a fixed tool-catalog preamble plus a
;;;;                         density lower than prose, so the price is calibrated with
;;;;                         J as its own unit instead of reusing the prose formula.
;;;;
;;;; The calibration is deterministic and has no model call: it is recalculated
;;;; from constant weights and the strings in hand.  `tools/token-calibration.py'
;;;; re-measures the provider and rewrites the fixture; the suite checks each
;;;; committed sample against these estimates and checks the fixture's
;;;; :calibration plist against the constants below.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `JSON.stringify(x).length' is the JSON writer's spelling, of THIS port's keys
;;;;     The original prices a block's structure by the length of its JSON
;;;;     spelling.  This port writes the block with EIKONAL.HARNESS.UTIL.JSON and
;;;;     prices that spelling with the calibrated text estimator, but the spelling
;;;;     is not identical to the original's: a plist key here is the kebab-case
;;;;     name of the field the original spells in camelCase, so a multi-word field
;;;;     differs.  The arithmetic follows this port's own JSON, which is the spelling
;;;;     it writes.
;;;;   `{ offloaded: _, ...reference }' is REMF
;;;;     An image block's structural price excludes its `offloaded' mark, exactly
;;;;     as the original's rest-destructuring does; REMF drops that one pair and
;;;;     keeps the remaining order.
;;;;   Provider tool-call arguments are priced as JSON members
;;;;     DeepSeek's prompt template charges by JSON member, not by the argument
;;;;     string's characters: an object member adds a fixed framing cost and a
;;;;     scalar value adds its own.  `%TOOL-CALL-ARGUMENTS-TOKENS' reads the
;;;;     arguments as JSON and prices that shape, falling back to the text
;;;;     estimator when a producer handed it a non-JSON string.

(in-package #:eikonal.harness.native.token-meter)

;;; ---------------------------------------------------------------------------
;;; The calibrated densities
;;; ---------------------------------------------------------------------------

(defconstant +chars-per-token+ 4
  "Legacy fixed text-density constant, retained for callers that still read it.

The calibrated estimator no longer uses it; ESTIMATE-TEXT-TOKENS prices the
characters of each string by their calibrated classes instead.")

(defconstant +cjk-token-hundredths+ 53
  "Calibrated cost of one CJK character, in hundredths of a token.")

(defconstant +word-token-hundredths+ 117
  "Calibrated cost of one ordinary Latin alphanumeric word, in hundredths of a token.

A word is a maximal run of ASCII letters, digits, or underscores, the same
lexeme the measurement script counted, except for the dense runs below.")

(defconstant +dense-character-hundredths+ 57
  "Calibrated cost of one character of a long dense ASCII run, in hundredths.

A run of at least sixteen ASCII word characters, or at least eight that contain a
digit, is priced per character instead of as one word: a SHA-256 hex digest
tokenizes near 0.57 tokens per character while ordinary English words merge into
one or two tokens.  Calibrated against the hex-digest samples.")

(defconstant +punctuation-token-hundredths+ 60
  "Calibrated cost of one non-alphanumeric, non-whitespace ASCII character, in
hundredths of a token.")

(defconstant +script-switch-token-hundredths+ 90
  "Calibrated extra cost of one CJK/Latin script switch, in hundredths of a token.

Mixed Chinese and English text tokenizes less efficiently than either script
alone; this weight is what the mixed-script samples measured.")

(defconstant +block-overhead+ 1
  "Per-block structural overhead for content-block framing.

Calibrated against the Messages protocol, whose request content is an array of
blocks; a single-block user message carries one block, and each additional block
adds one more.")

(defconstant +role-overhead+ 1
  "Per-message role framing added to every non-system message.

The observed provider template charges two tokens of role framing plus three
tokens of shared request setup for a first user message, two for an assistant
message, and one for a later user message.  One token is the long-conversation
average the estimator can apply without knowing a message's position; the
shared setup is therefore under-counted by a couple of tokens on short
conversations and cancels in the per-message average on long ones.")

(defconstant +system-role-overhead+ 1
  "Per-system-message framing: a system prompt is one top-level string, not a
content-block array, and adds one framing token beyond its text.")

(defconstant +tool-call-overhead+ 26
  "Fixed framing of one tool-call block, before its name and arguments.

The provider template wraps a tool call in its own structural tokens; a call with
a one-character name and an empty argument object measured 26 plus the name's
text price.")

(defconstant +tool-call-argument-key-tokens+ 14
  "Framing cost of one top-level JSON object member in tool-call arguments.")

(defconstant +tool-call-scalar-base-tokens+ 16
  "Framing base of a scalar or array tool-call argument value at top level.")

(defconstant +tool-call-array-base-tokens+ 14
  "Framing base of a top-level JSON array argument value.")

(defconstant +tool-call-nested-key-tokens+ 2
  "Cost of one object member nested inside a tool-call argument value.")

(defconstant +tool-call-nested-object-base-tokens+ 2
  "Base cost of a nested non-empty JSON object argument value.")

(defconstant +tool-call-array-value-base-tokens+ 2
  "Base cost of a JSON array argument value, nested or not.")

(defconstant +tool-call-literal-tokens+ 2
  "Cost of one scalar JSON value (number, boolean, null) in tool-call arguments.")

(defconstant +tool-schema-overhead+ 209
  "Fixed provider preamble charged once for a request carrying a tool catalog.

Measured on DeepSeek's Messages endpoint: a request with one tool costs this
much more than the same request without tools, before the schemas themselves.")

(defconstant +tool-schema-density-hundredths+ 77
  "Fraction of the calibrated text price of the tool JSON, in hundredths.

The provider renders tool schemas more compactly than prose, so the schema price
is 77% of ESTIMATE-TEXT-TOKENS of the canonical tools array plus the fixed
preamble above.")

;;; ---------------------------------------------------------------------------
;;; Text contents
;;; ---------------------------------------------------------------------------

(defun %cjk-character-p (character)
  "Whether CHARACTER is a CJK ideograph or kana/hangul letter."
  (let ((code (char-code character)))
    (or (<= #x3400 code #x4dbf)
        (<= #x4e00 code #x9fff)
        (<= #x3040 code #x30ff)
        (<= #xac00 code #xd7af))))

(defun %ascii-word-character-p (character)
  "Whether CHARACTER continues a Latin word run: ASCII alphanumeric or underscore."
  (let ((code (char-code character)))
    (or (<= #x30 code #x39)
        (<= #x41 code #x5a)
        (<= #x61 code #x7a)
        (char= character #\_))))

(defun %whitespace-character-p (character)
  "Whether CHARACTER is whitespace the tokenizer absorbs into the surrounding run."
  (member character '(#\Space #\Tab #\Newline #\Return #\Page) :test #'char=))

(defun %text-token-counts (text)
  "Answer the calibrated character classes of TEXT.

Values are the CJK character count, the ordinary Latin word count, the
punctuation count, the CJK/Latin script-switch count, and the character count of
long dense ASCII runs.  An ASCII word run containing a digit and at least eight
characters, or any run of at least sixteen, is dense and counted by character
rather than as one word.  A switch is counted only when an alphanumeric
character follows a character of the other script; punctuation and whitespace
between them do not hide it, which is what the measurement script counted too."
  (let ((cjk 0)
        (words 0)
        (punctuation 0)
        (switches 0)
        (dense 0)
        (run-length 0)
        (run-has-digit nil)
        (last nil))
    (labels ((end-run ()
               (when (plusp run-length)
                 (if (or (>= run-length 16)
                         (and (>= run-length 8) run-has-digit))
                     (incf dense run-length)
                     (incf words))
                 (setf run-length 0
                       run-has-digit nil))))
      (loop for character across text
            do (cond
                 ((%cjk-character-p character)
                  (end-run)
                  (incf cjk)
                  (when (eq last :latin) (incf switches))
                  (setf last :cjk))
                 ((%ascii-word-character-p character)
                  (incf run-length)
                  (when (digit-char-p character) (setf run-has-digit t))
                  ;; An underscore is part of the word run and also punctuation
                  ;; in the measured character-class count.
                  (unless (alphanumericp character) (incf punctuation))
                  (when (alphanumericp character)
                    (when (eq last :cjk) (incf switches))
                    (setf last :latin)))
                 ((alphanumericp character)
                  (end-run)
                  (when (eq last :cjk) (incf switches))
                  (setf last :latin))
                 ((%whitespace-character-p character)
                  (end-run))
                 (t
                  (end-run)
                  (incf punctuation))))
      (end-run))
    (values cjk words punctuation switches dense)))

(defun estimate-text-tokens (text)
  "Price one text string under the calibrated content densities.

TEXT is priced by CJK characters, ordinary Latin words, long dense ASCII runs,
punctuation, and CJK/Latin script switches; whitespace is absorbed into the word
and punctuation prices.  The answer is an integer in provider prompt tokens,
rounded up.  An empty string answers zero."
  (multiple-value-bind (cjk words punctuation switches dense)
      (%text-token-counts (or text ""))
    (ceiling (+ (* +cjk-token-hundredths+ cjk)
                (* +word-token-hundredths+ words)
                (* +dense-character-hundredths+ dense)
                (* +punctuation-token-hundredths+ punctuation)
                (* +script-switch-token-hundredths+ switches))
             100)))

;;; ---------------------------------------------------------------------------
;;; Tool-call argument JSON
;;; ---------------------------------------------------------------------------

(defun %json-array-value-tokens (items)
  "Price one JSON array ITEMS as a nested value."
  (+ +tool-call-array-value-base-tokens+
     (loop for item across items sum (%json-value-tokens item))
     (max 0 (1- (length items)))))

(defun %json-object-value-tokens (value)
  "Price one JSON object VALUE as a nested value."
  (if (eq value +empty-object+)
      1
      (+ +tool-call-nested-object-base-tokens+
         (loop for cell on value by #'cddr
               sum (+ +tool-call-nested-key-tokens+
                      (%json-value-tokens (second cell)))))))

(defun %json-value-tokens (value)
  "Price one parsed JSON value inside tool-call arguments."
  (cond
    ((stringp value) (estimate-text-tokens value))
    ((json-object-p value) (%json-object-value-tokens value))
    ((vectorp value) (%json-array-value-tokens value))
    (t +tool-call-literal-tokens+)))

(defun %tool-call-arguments-tokens (arguments)
  "Price the JSON ARGUMENTS string of one tool-call block.

A top-level object is billed per member; a top-level array or scalar adds its
base framing; anything that does not parse falls back to the text estimator so
a malformed producer string still has a bounded price."
  (if (or (null arguments) (zerop (length arguments)))
      0
      (handler-case
          (let ((value (json-parse arguments)))
            (cond
              ((json-object-p value)
               (if (eq value +empty-object+)
                   0
                   (loop for cell on value by #'cddr
                         sum (+ +tool-call-argument-key-tokens+
                                (%json-value-tokens (second cell))))))
              ((vectorp value)
               (+ +tool-call-array-base-tokens+
                  (%json-array-value-tokens value)))
              (t (+ +tool-call-scalar-base-tokens+
                    (%json-value-tokens value)))))
        (error (condition)
          (declare (ignore condition))
          (+ +tool-call-scalar-base-tokens+
             (estimate-text-tokens arguments))))))

;;; ---------------------------------------------------------------------------
;;; The estimator
;;; ---------------------------------------------------------------------------

(defun estimate-structural-block (block)
  "The structural JSON price of one block outside the typed pricing arms.

An image's `offloaded' mark is dropped first, because route pricing owns the
placeholder and offloading does not change the reference-only heuristic.  The
JSON spelling is priced by the calibrated text estimator, plus block framing."
  (let ((reference (if (eq (content-block-type block) :image)
                       (let ((copy (copy-list block)))
                         (remf copy :offloaded)
                         copy)
                       block)))
    (+ +block-overhead+ (estimate-text-tokens (json-stringify reference)))))

(defun estimate-content (blocks)
  "Price BLOCKS recursively under the calibrated estimator.

Text and reasoning blocks price their string plus block framing.  A tool call
prices its name, its JSON argument shape, and its call framing.  A tool result
prices its nested content plus its own block framing.  Unknown types, and image
references whose request price is route-owned, keep a structural JSON price."
  (let ((tokens 0))
    (loop for block across blocks
          do (incf tokens
                   (case (content-block-type block)
                     ((:text :reasoning)
                      (+ (estimate-text-tokens (or (getf block :text) ""))
                         +block-overhead+))
                     (:tool-call
                      (+ +tool-call-overhead+
                         (estimate-text-tokens (or (getf block :name) ""))
                         (%tool-call-arguments-tokens
                          (or (getf block :arguments) ""))))
                     (:tool-result
                      (+ (estimate-content (getf block :content)) +block-overhead+))
                     (otherwise (estimate-structural-block block)))))
    tokens))

(defun estimate-system-message (message)
  "Price the rendered system prompt: text density plus system-role framing.

Adapters serialize the prompt as a plain string, not as typed content blocks, so
there is no per-block overhead.  A message with no content prices as zero, the
original's \"no system prompt\"."
  (let ((content (message-content message)))
    (if (zerop (length content))
        0
        (let ((text (with-output-to-string (out)
                      (loop for block across content
                            do (if (eq (content-block-type block) :text)
                                   (write-string (getf block :text) out)
                                   (write-string (json-stringify block) out))))))
          (+ (estimate-text-tokens text) +system-role-overhead+)))))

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
a surface node, so the tools array is the envelope's only priced field.  The
provider charges a fixed catalog preamble plus a calibrated fraction of the
schema text, so an absent or empty catalog prices as zero."
  (let ((tools (and header (getf header :tools))))
    (if (or (null tools) (zerop (length tools)))
        0
        (+ +tool-schema-overhead+
           (ceiling (* +tool-schema-density-hundredths+
                       (estimate-text-tokens (json-stringify tools)))
                    100)))))
