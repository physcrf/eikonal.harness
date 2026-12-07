;;;; html-to-markdown.lisp --- the shared HTML→Markdown converter and its depth preflight
;;;;
;;;; Port of the turndown configuration in
;;;; `packages/web/tool-web/src/fetch.ts': the fixed style options
;;;; (`headingStyle: atx', `codeBlockStyle: fenced', `bulletListMarker: -'), the
;;;; GFM plugin (tables and strikethrough), the `removeNonVisibleContent' custom
;;;; rule, and the two span-count-free table rules.  The rules the original
;;;; leaves alone are turndown's defaults, ported from its own source.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The DOM is PLUMP's, not turndown's bundled domino
;;;;     `turndown()' parses through `@mixmark-io/domino' after wrapping the input
;;;;     in a custom element.  Here PLUMP:PARSE builds the DOM and its document
;;;;     root is walked directly.  PLUMP lower-cases tag names and decodes
;;;;     entities exactly as domino does for the inputs the suite pins, but it
;;;;     does not insert the implicit `tbody' an HTML parser adds, and it is
;;;;     lenient about `<?pi>' and a tag like `<1bad>' in its own way.  The
;;;;     `isTableHeadingRow' test is therefore written against the intent — “the
;;;;     section is a THEAD, or this row is the table's first row” — resolved over
;;;;     the table's descendant rows, rather than against `section.parentElement'
;;;;     + `table.rows[0]', which assumes the inserted `tbody' and would never
;;;;     match the PLUMP tree.
;;;;   Malformed markup is corrected by whichever parser is under it
;;;;     turndown wraps the input in `<x-turndown id="turndown-root">' and lets
;;;;     domino sort it out; PLUMP parses the string directly.  The two agree on
;;;;     everything the suite pins — comments are dropped, an unterminated
;;;;     `<script' keeps its body as raw text until the end, a self-closed
;;;;     `</script/>' closes it, and a quoted `>' inside a tag does not — but
;;;;     where domino would invent a `head'/`body' split or re-parent a stray
;;;;     tag, PLUMP keeps the document flat.  The cases that pin a DOM shape
;;;;     inside such a document are the ones deliberately not carried over.
;;;;   The depth preflight is unchanged
;;;;     `exceedsConversionDepth' is a pure string scan over the decoded body and
;;;;     does not touch either DOM, so it is ported line for line with its
;;;;     original bounds (the comment rule, the raw-text skip, the quoted `>'
;;;;     tolerance, and the closing-tag-for-the-current-element rule).
;;;;   A table cell's index counts child nodes
;;;;     `indexOf(row.childNodes, cell)' counts every child node.  The same
;;;;     expression is ported over PLUMP's `children', including text nodes, so
;;;;     the two agree wherever they agreed before.
;;;;   `tableColCount' counts cells, not child nodes
;;;;     The original takes the widest row's `childNodes.length'.  PLUMP keeps no
;;;;     whitespace text nodes between cells for the pinned inputs, and counting
;;;;     the `th'/`td' children is the same number there while resisting a stray
;;;;     text node; the empty-header width can therefore differ only for markup
;;;;     neither test pins.
;;;;   A kept table's HTML is PLUMP's serialization
;;;;     GFM's `keep' branch wraps `node.outerHTML' when the table holds a list,
;;;;     heading, rule, or blockquote.  `node' is a PLUMP element and
;;;;     PLUMP:SERIALIZE is its `outerHTML'; attribute quoting and self-closing
;;;;     spelling can differ from domino's for markup neither test pins.
;;;;   Whitespace classes are the ASCII ones
;;;;     turndown's `\s' is the full Unicode whitespace set.  The port keeps the
;;;;     ASCII set plus the no-break space, which is what real pages carry.
;;;;   The escape rules are applied in the original's order
;;;;     turndown's `markdownEscapes' is thirteen sequential substitutions, and
;;;;     they are applied in the same order here, so an escaped character a later
;;;;     rule introduces is not re-escaped.

(in-package #:eikonal.harness.native.tool-web)

;;; ---------------------------------------------------------------------------
;;; Fixed converter options
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +fence+ "```"
  :test #'equalp
  :documentation "The fenced-code-block fence, turndown's `fence' default fixed by the original.")

(alexandria:define-constant +bullet-list-marker+ "-"
  :test #'equalp
  :documentation "The bullet marker, the original's `bulletListMarker'.")

(alexandria:define-constant +em-delimiter+ "_"
  :test #'equalp
  :documentation "The emphasis delimiter, turndown's `emDelimiter' default.")

(alexandria:define-constant +strong-delimiter+ "**"
  :test #'equalp
  :documentation "The strong delimiter, turndown's `strongDelimiter' default.")

(alexandria:define-constant +line-break+ "  "
  :test #'equalp
  :documentation "The `br' replacement, turndown's `br' default (two spaces then a newline).")

(alexandria:define-constant +horizontal-rule+ "* * *"
  :test #'equalp
  :documentation "The horizontal-rule text, turndown's `hr' default.")

;;; ---------------------------------------------------------------------------
;;; Element vocabularies
;;; ---------------------------------------------------------------------------
;;; Lower-case, because PLUMP lower-cases a tag name where the original compares
;;; an upper-case `nodeName'.

(alexandria:define-constant +block-elements+ '("address" "article" "aside" "audio" "blockquote" "body" "canvas" "center"
    "dd" "dir" "div" "dl" "dt" "fieldset" "figcaption" "figure" "footer" "form"
    "frameset" "h1" "h2" "h3" "h4" "h5" "h6" "header" "hgroup" "hr" "html"
    "isindex" "li" "main" "menu" "nav" "noframes" "noscript" "ol" "output" "p"
    "pre" "section" "table" "tbody" "td" "tfoot" "th" "thead" "tr" "ul")
  :test #'equalp
  :documentation "turndown's block elements, which decide the blank and default replacements.")

(alexandria:define-constant +void-elements+ '("area" "base" "br" "col" "command" "embed" "hr" "img" "input" "keygen"
    "link" "meta" "param" "source" "track" "wbr")
  :test #'equalp
  :documentation "turndown's void elements.")

(alexandria:define-constant +meaningful-when-blank-elements+ '("a" "table" "thead" "tbody" "tfoot" "th" "td" "iframe" "script" "audio" "video")
  :test #'equalp
  :documentation "turndown's elements that stay meaningful when blank.")

(alexandria:define-constant +raw-text-elements+ '("script" "style" "noscript")
  :test #'equalp
  :documentation "Elements whose contents HTML parses as text until their matching end tag.")

(alexandria:define-constant +max-conversion-depth+ 512
  :test #'equalp
  :documentation "Nesting-depth ceiling above which HTML skips conversion and passes through raw.

Conversion runs synchronously, and unclosed-tag nesting makes a DOM tree (and the
walk over it) superlinear, during which the cooperative timeout cannot fire;
512 is far above real content and far below weaponizable.")

;;; ---------------------------------------------------------------------------
;;; Characters
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +collapse-whitespace+ '(#\Space #\Tab #\Newline #\Return)
  :test #'equalp
  :documentation "The characters `/[ \\r\\n\\t]+/' collapses, which is ASCII whitespace minus FF/VT.")

(alexandria:define-constant +js-whitespace+ (list #\Space #\Tab #\Newline #\Return #\Page #\Vt (code-char 160))
  :test #'equalp
  :documentation "The characters the port treats as `\\s': the ASCII set plus the no-break space.")

(defun %ascii-ws-p (character)
  "Whether CHARACTER is `[ \\t\\r\\n]'."
  (member character '(#\Space #\Tab #\Newline #\Return) :test #'char=))

(defun %ws-p (character)
  "Whether CHARACTER is one of the whitespace characters the port admits."
  (member character +js-whitespace+ :test #'char=))

(defun %name-character-p (character)
  "Whether CHARACTER is `[a-zA-Z0-9-]'."
  (or (char<= #\a character #\z)
      (char<= #\A character #\Z)
      (char<= #\0 character #\9)
      (char= character #\-)))

(defun %alpha-character-p (character)
  "Whether CHARACTER is `[a-zA-Z]'."
  (or (char<= #\a character #\z) (char<= #\A character #\Z)))

(defun %js-trim (text)
  "TEXT without leading or trailing JavaScript whitespace, `.trim()'."
  (string-trim +js-whitespace+ text))

(defun %whitespace-only-p (text)
  "Whether TEXT is empty or made only of JavaScript whitespace, `/^\\s*$/i'."
  (every #'%ws-p text))

(defun %string-replace-char (text character replacement)
  "TEXT with every CHARACTER exchanged for REPLACEMENT."
  (with-output-to-string (out)
    (loop for c across text
          do (if (char= c character) (write-string replacement out) (write-char c out)))))

;;; ---------------------------------------------------------------------------
;;; Node helpers
;;; ---------------------------------------------------------------------------

(defun %tag (node)
  "NODE's lower-case tag name, or NIL when it is not an element."
  (and (plump:element-p node) (plump:tag-name node)))

(defun %parent (node)
  "NODE's parent, or NIL when NODE has none — PLUMP's document root among them."
  (and (plump:child-node-p node) (plump:parent node)))

(defun %tag-member-p (node names)
  "Whether NODE is an element whose tag is a member of NAMES."
  (let ((tag (%tag node)))
    (and tag (member tag names :test #'string=))))

(defun %node-text (node)
  "NODE's text content: its own text, or every descendant text concatenated."
  (cond ((plump:nesting-node-p node) (plump:text node))
        ((plump:textual-node-p node) (plump:text node))
        (t "")))

;;; PLUMP's sibling accessors search the parent's child vector, so a conversion
;;; that asks for a node's neighbours once per node would be quadratic on a page
;;; with many siblings.  One index table, built after whitespace collapsing
;;; freezes the tree, makes every neighbour lookup constant time.

(defvar *child-index* nil
  "Eq table from a node to its position among its parent's children, or NIL.")

(defun %index-tree (node table)
  "Record every node under NODE's position among its parent's children in TABLE."
  (when (plump:nesting-node-p node)
    (let ((children (plump:children node)))
      (loop for index from 0 below (length children)
            do (setf (gethash (aref children index) table) index)
               (%index-tree (aref children index) table)))))

(defun %neighbour (node offset)
  "NODE's sibling OFFSET positions away, or NIL when it has none."
  (let ((parent (%parent node)))
    (when parent
      (let* ((children (plump:children parent))
             (index (or (and *child-index* (gethash node *child-index*))
                        (loop for position from 0 below (length children)
                              when (eq (aref children position) node)
                                return position))))
        (when index
          (let ((target (+ index offset)))
            (when (and (<= 0 target) (< target (length children)))
              (aref children target))))))))

(defun %descendant-has-tag-p (node names)
  "Whether NODE has a descendant, not NODE itself, whose tag is a member of NAMES."
  (when (plump:nesting-node-p node)
    (loop for child across (plump:children node)
          thereis (or (%tag-member-p child names)
                      (%descendant-has-tag-p child names)))))

(defun %first-descendant-tag (node name)
  "The first descendant element of NODE whose tag is NAME, or NIL."
  (when (plump:nesting-node-p node)
    (loop for child across (plump:children node)
          do (cond ((%tag-member-p child (list name)) (return child))
                   (t (let ((found (%first-descendant-tag child name)))
                        (when found (return found))))))))

(defun %is-blank (node)
  "turndown's `isBlank': no visible content and nothing that keeps it meaningful."
  (and (not (%tag-member-p node +void-elements+))
       (not (%tag-member-p node +meaningful-when-blank-elements+))
       (%whitespace-only-p (%node-text node))
       (not (%descendant-has-tag-p node +void-elements+))
       (not (%descendant-has-tag-p node +meaningful-when-blank-elements+))))

(defun %block-p (node)
  "Whether NODE is a block element."
  (%tag-member-p node +block-elements+))

(defun %code-context-p (node)
  "Whether NODE sits inside a `code' element (or is one)."
  (loop for parent = (%parent node) then (%parent parent)
        while parent
        thereis (equal "code" (%tag parent))))

;;; ---------------------------------------------------------------------------
;;; Flanking whitespace
;;; ---------------------------------------------------------------------------

(defun %edge-whitespace (text)
  "The six edges of TEXT that turndown's `edgeWhitespace' computes.
Returns (VALUES LEADING LEADING-ASCII LEADING-NON-ASCII TRAILING TRAILING-NON-ASCII TRAILING-ASCII)."
  (let* ((length (length text))
         (leading-length (loop for index from 0 below length
                               while (%ws-p (char text index))
                               finally (return index)))
         (leading (subseq text 0 leading-length))
         (leading-ascii-length (loop for index from 0 below leading-length
                                     while (%ascii-ws-p (char text index))
                                     finally (return index)))
         (leading-ascii (subseq text 0 leading-ascii-length))
         (leading-non-ascii (subseq text leading-ascii-length leading-length))
         (trailing-length
           (if (= leading-length length)
               0
               (loop for index downfrom (1- length) to leading-length
                     while (%ws-p (char text index))
                     count 1)))
         (trailing (subseq text (- length trailing-length)))
         (trailing-ascii-length
           (loop for index downfrom (1- length) to (- length trailing-length)
                 while (%ascii-ws-p (char text index))
                 count 1))
         (trailing-ascii (subseq text (- length trailing-ascii-length)))
         (trailing-non-ascii (subseq text (- length trailing-length)
                                     (- length trailing-ascii-length))))
    (values leading leading-ascii leading-non-ascii
            trailing trailing-non-ascii trailing-ascii)))

(defun %flanked-by-whitespace-p (side node)
  "Whether NODE is flanked by whitespace on SIDE, `isFlankedByWhitespace'."
  (let ((sibling (%neighbour node (if (eq side :left) -1 1))))
    (when sibling
      (cond ((plump:text-node-p sibling)
             (let ((text (plump:text sibling)))
               (if (eq side :left)
                   (and (plusp (length text)) (char= (char text (1- (length text))) #\Space))
                   (and (plusp (length text)) (char= (char text 0) #\Space)))))
            ((plump:element-p sibling)
             (when (not (%block-p sibling))
               (let ((text (%node-text sibling)))
                 (if (eq side :left)
                     (and (plusp (length text)) (char= (char text (1- (length text))) #\Space))
                     (and (plusp (length text)) (char= (char text 0) #\Space))))))
            (t nil)))))

(defun %flanking-whitespace (node)
  "NODE's flanking whitespace, as the two values turndown's `flankingWhitespace' returns."
  (if (%block-p node)
      (values "" "")
      (multiple-value-bind (leading leading-ascii leading-non-ascii
                            trailing trailing-non-ascii trailing-ascii)
          (%edge-whitespace (%node-text node))
        (when (and (plusp (length leading-ascii)) (%flanked-by-whitespace-p :left node))
          (setf leading leading-non-ascii))
        (when (and (plusp (length trailing-ascii)) (%flanked-by-whitespace-p :right node))
          (setf trailing trailing-non-ascii))
        (values leading trailing))))

;;; ---------------------------------------------------------------------------
;;; Whitespace collapsing
;;; ---------------------------------------------------------------------------

(defun %collapse-runs (text)
  "TEXT with each run of `[ \\r\\n\\t]' replaced by one space."
  (with-output-to-string (out)
    (let ((in-run nil))
      (loop for c across text
            do (if (member c +collapse-whitespace+ :test #'char=)
                   (unless in-run (write-char #\Space out) (setf in-run t))
                   (progn (write-char c out) (setf in-run nil)))))))

(defun %strip-trailing-space (text)
  "TEXT with one trailing space removed, `/ $/'."
  (if (and (plusp (length text)) (char= (char text (1- (length text))) #\Space))
      (subseq text 0 (1- (length text)))
      text))

;;; A conversion walks a tree whose nodes may number in the hundreds of
;;; thousands, and PLUMP's sibling accessors each search the parent's child
;;; vector from the start, which would make the walk quadratic.  The traversal
;;; below keeps its own stack of (PARENT CHILDREN INDEX) frames — the position
;;; PLUMP'S CHILD-POSITION recomputes — so every step is constant time.  That
;;; stack is what turndown's `next' expresses through `nextSibling'/`parentNode'.

;;; STACK's top frame describes the node last visited, so a sibling step reads
;;; it in place, a descend pushes for the new node, and climbing pops.  That is
;;; `nextSibling', `firstChild', and `parentNode' in constant time.

(defun %frame-next-sibling (stack)
  "Advance STACK's top frame to the next sibling.
Answers (VALUES NEXT STACK), NEXT being NIL at the end of the sibling list."
  (let* ((frame (first stack))
         (children (second frame))
         (index (1+ (third frame))))
    (if (< index (length children))
        (progn (setf (third frame) index) (values (aref children index) stack))
        (values nil stack))))

(defun %frame-up (stack)
  "Climb out of STACK's top frame.
Answers (VALUES PARENT STACK), PARENT being the node the frame belongs to."
  (values (first (first stack)) (rest stack)))

(defun %remove-and-advance (node stack)
  "Remove NODE from its parent and answer (VALUES NEXT STACK) for the next node.

STACK's top frame is NODE's position; removing shifts the siblings left, so the
node now at that index is NODE's former next sibling, which is what turndown's
`remove' answers."
  (let* ((frame (first stack))
         (children (second frame))
         (index (third frame)))
    (plump:remove-child node)
    (if (< index (length children))
        (values (aref children index) stack)
        (%frame-up stack))))

(defun %turndown-next (prev current is-pre stack)
  "turndown's `next': the node after CURRENT in its own depth-first sequence.

STACK is the (PARENT CHILDREN INDEX) frame list whose top describes CURRENT.
Answers (VALUES NEXT STACK).  The frame list is threaded through explicitly
rather than mutated in place, because a push or pop on a list local to this
function would not reach the caller's binding."
  (if (or (and prev (eq (%parent prev) current)) (funcall is-pre current))
      (multiple-value-bind (sibling stack) (%frame-next-sibling stack)
        (if sibling (values sibling stack) (%frame-up stack)))
      (let ((children (if (plump:nesting-node-p current)
                          (plump:children current)
                          #())))
        (if (plusp (length children))
            (values (aref children 0) (cons (list current children 0) stack))
            (multiple-value-bind (sibling stack) (%frame-next-sibling stack)
              (if sibling (values sibling stack) (%frame-up stack)))))))

(defun %collapse-whitespace (element)
  "Collapse whitespace and drop comments across ELEMENT, mutating it.

The port of turndown's `collapseWhitespace': runs of spaces, tabs, newlines, and
returns become one space; a leading space after existing whitespace is dropped;
a trailing space before a block boundary is dropped; and every node that is
neither text, CDATA, nor an element — a comment, doctype, or processing
instruction — is removed before conversion."
  (let ((is-pre (lambda (node) (%tag-member-p node '("pre")))))
    (when (or (null (plump:first-child element)) (funcall is-pre element))
      (return-from %collapse-whitespace nil))
    (let ((stack (list (list element (plump:children element) 0)))
          (node (aref (plump:children element) 0))
          (prev nil)
          (prev-text nil)
          (keep-leading-ws nil))
      (loop while (and node (not (eq node element)))
            do (let ((removed nil))
                 (cond
                   ((or (plump:text-node-p node) (plump:cdata-p node))
                    (let ((text (%collapse-runs (plump:text node))))
                      (when (and (or (null prev-text)
                                     (let ((previous (plump:text prev-text)))
                                       (and (plusp (length previous))
                                            (char= (char previous (1- (length previous))) #\Space))))
                                 (not keep-leading-ws)
                                 (plusp (length text))
                                 (char= (char text 0) #\Space))
                        (setf text (subseq text 1)))
                      (if (zerop (length text))
                          (progn (multiple-value-setq (node stack)
                                   (%remove-and-advance node stack))
                                 (setf removed t))
                          (progn (setf (plump:text node) text)
                                 (setf prev-text node)))))
                   ((plump:element-p node)
                    (cond ((or (%block-p node) (%tag-member-p node '("br")))
                           (when prev-text
                             (setf (plump:text prev-text)
                                   (%strip-trailing-space (plump:text prev-text))))
                           (setf prev-text nil keep-leading-ws nil))
                          ((or (%tag-member-p node +void-elements+) (funcall is-pre node))
                           (setf prev-text nil keep-leading-ws t))
                          (prev-text (setf keep-leading-ws nil))))
                   (t (multiple-value-setq (node stack)
                        (%remove-and-advance node stack))
                      (setf removed t)))
                 (unless removed
                   (multiple-value-bind (next next-stack)
                       (%turndown-next prev node is-pre stack)
                     (setf prev node node next stack next-stack)))))
      (when prev-text
        (setf (plump:text prev-text)
              (%strip-trailing-space (plump:text prev-text)))
        (when (zerop (length (plump:text prev-text)))
          (plump:remove-child prev-text))))
    nil))

;;; ---------------------------------------------------------------------------
;;; Markdown escaping
;;; ---------------------------------------------------------------------------

(defun %escape-markdown (text)
  "TEXT with turndown's `markdownEscapes' applied in the original's order."
  (let ((s (%string-replace-char text #\\ "\\\\")))
    (setf s (%string-replace-char s #\* "\\*"))
    (when (and (plusp (length s)) (char= (char s 0) #\-))
      (setf s (concatenate 'string "\\" s)))
    (when (and (>= (length s) 2) (char= (char s 0) #\+) (char= (char s 1) #\Space))
      (setf s (concatenate 'string "\\" s)))
    (when (and (plusp (length s)) (char= (char s 0) #\=))
      (setf s (concatenate 'string "\\" s)))
    (let ((hashes (loop for c across s while (char= c #\#) count 1)))
      (when (and (>= hashes 1) (<= hashes 6)
                 (< hashes (length s)) (char= (char s hashes) #\Space))
        (setf s (concatenate 'string "\\" s))))
    (setf s (%string-replace-char s #\` "\\`"))
    (when (and (>= (length s) 3) (string= s "~~~" :end1 3))
      (setf s (concatenate 'string "\\" s)))
    (setf s (%string-replace-char s #\[ "\\["))
    (setf s (%string-replace-char s #\] "\\]"))
    (when (and (plusp (length s)) (char= (char s 0) #\>))
      (setf s (concatenate 'string "\\" s)))
    (setf s (%string-replace-char s #\_ "\\_"))
    (let ((digits (loop for c across s while (digit-char-p c) count 1)))
      (when (and (>= digits 1) (< (1+ digits) (length s))
                 (char= (char s digits) #\.) (char= (char s (1+ digits)) #\Space))
        (setf s (concatenate 'string (subseq s 0 digits) "\\" (subseq s digits)))))
    s))

;;; ---------------------------------------------------------------------------
;;; Newline joining and trimming
;;; ---------------------------------------------------------------------------

(defun %trim-leading-newlines (text)
  "TEXT without leading newlines, turndown's `trimLeadingNewlines'."
  (subseq text (loop for index from 0 below (length text)
                     while (char= (char text index) #\Newline)
                     finally (return index))))

(defun %trim-trailing-newlines (text)
  "TEXT without trailing newlines, turndown's `trimTrailingNewlines'."
  (let ((end (length text)))
    (loop while (and (plusp end) (char= (char text (1- end)) #\Newline)) do (decf end))
    (subseq text 0 end)))

(defun %trim-newlines (text)
  "TEXT without leading or trailing newlines."
  (%trim-trailing-newlines (%trim-leading-newlines text)))

(defun %collapse-newline-runs (text)
  "TEXT with each run of newlines replaced by one, `/\\n+/g'."
  (with-output-to-string (out)
    (loop with position = 0
          while (< position (length text))
          do (if (char= (char text position) #\Newline)
                 (progn (write-char #\Newline out)
                        (loop while (and (< position (length text))
                                         (char= (char text position) #\Newline))
                              do (incf position)))
                 (progn (write-char (char text position) out) (incf position))))))

(defun %join (output replacement)
  "Join REPLACEMENT onto OUTPUT with turndown's newline rule."
  (let* ((s1 (%trim-trailing-newlines output))
         (s2 (%trim-leading-newlines replacement))
         (newlines (max (- (length output) (length s1))
                        (- (length replacement) (length s2))))
         (separator (subseq (format nil "~%~%") 0 (min newlines 2))))
    (concatenate 'string s1 separator s2)))

(defun %post-process (output)
  "turndown's `postProcess': trim leading newlines and trailing whitespace."
  (let* ((start (loop for index from 0 below (length output)
                      while (member (char output index) '(#\Tab #\Return #\Newline) :test #'char=)
                      finally (return index)))
         (trimmed (subseq output start))
         (end (length trimmed)))
    (loop while (and (plusp end) (%ws-p (char trimmed (1- end)))) do (decf end))
    (subseq trimmed 0 end)))

;;; ---------------------------------------------------------------------------
;;; The custom rules the original configures
;;; ---------------------------------------------------------------------------

(defun %render-table-cell (content index)
  "Render one GFM table cell without interpreting HTML span counts."
  (let* ((prefix (if (zerop index) "| " " "))
         (trimmed (%js-trim content))
         (newline-return
           (with-output-to-string (out)
             (loop with position = 0
                   while (< position (length trimmed))
                   do (if (and (char= (char trimmed position) #\Newline)
                               (< (1+ position) (length trimmed))
                               (char= (char trimmed (1+ position)) #\Return))
                          (progn (write-string "<br>" out) (incf position 2))
                          (progn (write-char (char trimmed position) out) (incf position))))))
         (broken (with-output-to-string (out)
                   (loop for character across newline-return
                         do (if (char= character #\Newline)
                                (write-string "<br>" out)
                                (write-char character out)))))
         (escaped (with-output-to-string (out)
                    (loop with position = 0
                          while (< position (length broken))
                          do (if (char= (char broken position) #\|)
                                 (progn (write-string "\\|" out)
                                        (loop while (and (< position (length broken))
                                                         (char= (char broken position) #\|))
                                              do (incf position)))
                                 (progn (write-char (char broken position) out)
                                        (incf position))))))
         (padded (concatenate 'string escaped
                              (make-string (max 0 (- 3 (length escaped)))
                                           :initial-element #\Space))))
    (concatenate 'string prefix padded " |")))

(defun %cells (row)
  "ROW's `th' and `td' children, in order."
  (when (plump:nesting-node-p row)
    (loop for child across (plump:children row)
          when (%tag-member-p child '("th" "td"))
            collect child)))

(defun %element-child-index (node)
  "NODE's index among its parent's children, counting every child node."
  (or (and *child-index* (gethash node *child-index*))
      (let ((parent (%parent node)))
        (loop for index from 0
              for child across (plump:children parent)
              when (eq child node) return index))))

(defun %element-index (node)
  "NODE's index among its parent's element children, `indexOf(parent.children, node)'."
  (let* ((parent (%parent node))
         (children (plump:children parent))
         (limit (or (and *child-index* (gethash node *child-index*)) (length children)))
         (index 0))
    (loop for position from 0 below limit
          when (plump:element-p (aref children position)) do (incf index))
    index))

(defun %last-element (node)
  "NODE's last element child, or NIL."
  (when (plump:nesting-node-p node)
    (let ((children (plump:children node)))
      (loop for index downfrom (1- (length children)) to 0
            when (plump:element-p (aref children index)) return (aref children index)))))

(defun %table-rows (table)
  "Every descendant `tr' of TABLE, in document order."
  (let ((rows '()))
    (labels ((walk (node)
               (when (plump:nesting-node-p node)
                 (loop for child across (plump:children node)
                       do (when (plump:element-p child)
                            (when (equal "tr" (%tag child)) (push child rows))
                            (walk child))))))
      (walk table))
    (nreverse rows)))

(defun %parent-table (node)
  "The nearest `table' ancestor of NODE, or NIL."
  (loop for parent = (%parent node) then (%parent parent)
        while parent
        when (equal "table" (%tag parent)) return parent))

(defun %first-table-row (table)
  "TABLE's first descendant `tr', or NIL."
  (labels ((walk (node)
             (when (plump:nesting-node-p node)
               (loop for child across (plump:children node)
                     do (when (plump:element-p child)
                          (when (equal "tr" (%tag child)) (return-from walk child))
                          (let ((found (walk child)))
                            (when found (return-from walk found))))))))
    (walk table)))

(defun %is-table-heading-row (row)
  "Whether ROW is the table's Markdown heading row.
A THEAD row, or the first row of the table, whose every cell is a `th'."
  (let ((section (%parent row))
        (table (%parent-table row))
        (cells (%cells row)))
    (and (or (equal "thead" (%tag section))
             (and table (eq row (%first-table-row table))))
         (every (lambda (cell) (equal "th" (%tag cell))) cells))))

(defun %style-declarations (style)
  "STYLE split on `;' into raw declarations."
  (loop with start = 0
        for position = (position #\; style :start start)
        for end = (or position (length style))
        collect (subseq style start end)
        while position
        do (setf start (1+ position))))

(defun %strip-important (value)
  "VALUE with a trailing `!important' and surrounding whitespace removed."
  (let* ((trimmed (%js-trim value))
         (end (length trimmed)))
    (if (and (>= end 10)
             (string-equal trimmed "!important" :start1 (- end 10) :end1 end))
        (%js-trim (subseq trimmed 0 (- end 10)))
        trimmed)))

(defun %style-property (node name)
  "NODE's inline-style NAME as lower-case text, the last declaration winning."
  (let ((style (plump:get-attribute node "style"))
        (result nil))
    (when style
      (dolist (declaration (%style-declarations style))
        (let ((separator (position #\: declaration)))
          (when separator
            (let ((property (string-downcase (%js-trim (subseq declaration 0 separator))))
                  (value (string-downcase
                          (%strip-important (subseq declaration (1+ separator))))))
              (when (equal property name) (setf result value)))))))
    result))

(defun %style-hides-p (node)
  "Whether NODE's inline style hides it: `display:none' or a hidden visibility."
  (let ((style (plump:get-attribute node "style")))
    (and style
         (some (lambda (declaration)
                 (let ((separator (position #\: declaration)))
                   (when separator
                     (let ((property (string-downcase (%js-trim (subseq declaration 0 separator))))
                           (value (string-downcase
                                   (%strip-important (subseq declaration (1+ separator))))))
                       (or (and (equal property "display") (equal value "none"))
                           (and (equal property "visibility")
                                (or (equal value "hidden") (equal value "collapse"))))))))
               (%style-declarations style)))))

(defun %remove-non-visible-p (node)
  "Whether NODE is content the custom rule drops wholesale."
  (and (plump:element-p node)
       (let ((tag (%tag node)))
         (or (member tag '("script" "style" "noscript" "template" "iframe"
                           "object" "embed")
                     :test #'string=)
             (plump:has-attribute node "hidden")
             (let ((aria (plump:get-attribute node "aria-hidden")))
               (and aria (equal "true" (string-downcase aria))))
             (and (equal tag "input")
                  (let ((type (plump:get-attribute node "type")))
                    (and type (equal "hidden" (string-downcase type)))))
             (%style-hides-p node)))))

(defun %task-list-item-p (node)
  "Whether NODE is a checkbox input inside a list item, GFM's task-list rule."
  (and (plump:element-p node)
       (or (equal "checkbox" (plump:get-attribute node "type"))
           (equal "checkbox" (plump:get-attribute node "role")))
       (let ((parent (%parent node))
             (grandparent (and (%parent node) (%parent (%parent node)))))
         (and parent
              (or (equal "li" (%tag parent))
                  (and (equal "label" (%tag parent)) (equal "li" (%tag grandparent)))
                  (and (equal "span" (%tag parent)) (equal "li" (%tag grandparent))))))))

(defun %task-list-item (node)
  "The replacement for a task-list checkbox NODE."
  (let ((checked (if (equal "input" (%tag node))
                     (and (plump:has-attribute node "checked") t)
                     (equal "true" (plump:get-attribute node "aria-checked")))))
    (if checked "[x] " "[ ] ")))

(defun %language-in (class)
  "The `language-xxx' marker in CLASS, or NIL."
  (let ((start (search "language-" class)))
    (when start
      (let* ((from (+ start 9))
             (end (loop for index from from below (length class)
                        while (and (not (%ws-p (char class index))))
                        finally (return index))))
        (when (> end from) (subseq class from end))))))

(defun %highlight-language (class)
  "The `highlight-text|source-xxx' marker in CLASS, or NIL."
  (loop for prefix in '("highlight-text-" "highlight-source-")
        for start = (search prefix class)
        when start
          do (let* ((from (+ start (length prefix)))
                    (end (loop for index from from below (length class)
                               while (let ((c (char class index)))
                                       (or (char<= #\a c #\z) (char<= #\0 c #\9)))
                               finally (return index))))
               (when (> end from) (return (subseq class from end))))))

(defun %fenced-code-block-p (node)
  "Whether NODE is a `pre' whose only child is a `code' element."
  (and (equal "pre" (%tag node))
       (let ((child (plump:first-child node)))
         (and child (%tag-member-p child '("code"))))))

(defun %strip-one-trailing-newline (text)
  "TEXT with at most one trailing newline removed, `replace(/\\n$/, \"\")'."
  (if (and (plusp (length text)) (char= (char text (1- (length text))) #\Newline))
      (subseq text 0 (1- (length text)))
      text))

(defun %fenced-code-block (node)
  "The fenced code block for a `pre'/`code' NODE."
  (let* ((code-node (plump:first-child node))
         (class (or (plump:get-attribute code-node "class") ""))
         (language (or (%language-in class) ""))
         (code (plump:text code-node))
         (fence-size 3))
    (dolist (line (loop with start = 0
                        for position = (position #\Newline code :start start)
                        collect (subseq code start position)
                        while position
                        do (setf start (1+ position))))
      (let ((ticks (loop for index from 0 below (length line)
                         while (char= (char line index) #\`)
                         finally (return index))))
        (when (and (>= ticks 3) (>= ticks fence-size))
          (setf fence-size (1+ ticks)))))
    (format nil "~%~%~a~a~%~a~%~a~%~%"
            (make-string fence-size :initial-element #\`)
            language (%strip-one-trailing-newline code)
            (make-string fence-size :initial-element #\`))))

(defun %highlighted-code-block-p (node)
  "Whether NODE is a `div.highlight-*' wrapping a `pre', GFM's rule."
  (and (equal "div" (%tag node))
       (%highlight-language (or (plump:get-attribute node "class") ""))
       (let ((child (plump:first-child node)))
         (and child (%tag-member-p child '("pre"))))))

(defun %highlighted-code-block (node)
  "The fenced code block for a highlighted NODE."
  (let* ((class (or (plump:get-attribute node "class") ""))
         (language (%highlight-language class))
         (code (plump:text (plump:first-child node))))
    (format nil "~%~%~a~a~%~a~%~a~%~%" +fence+ language code +fence+)))

(defun %inline-code-p (node)
  "Whether NODE is an inline `code' element, not a fenced block's only child."
  (and (equal "code" (%tag node))
       (not (and (equal "pre" (%tag (%parent node)))
                 (null (%neighbour node -1))
                 (null (%neighbour node 1))))))

(defun %collapse-code-newlines (text)
  "TEXT with line breaks replaced by a space, `/\\r?\\n|\\r/g'."
  (with-output-to-string (out)
    (loop with index = 0
          while (< index (length text))
          do (let ((c (char text index)))
               (cond ((and (char= c #\Return) (< (1+ index) (length text))
                           (char= (char text (1+ index)) #\Newline))
                      (write-char #\Space out) (incf index 2))
                     ((or (char= c #\Return) (char= c #\Newline))
                      (write-char #\Space out) (incf index))
                     (t (write-char c out) (incf index)))))))

(defun %backtick-runs (text)
  "Every maximal run of backticks in TEXT, as a list of strings."
  (loop with index = 0
        with runs = '()
        while (< index (length text))
        do (if (char= (char text index) #\`)
               (let ((start index))
                 (loop while (and (< index (length text)) (char= (char text index) #\`))
                       do (incf index))
                 (push (subseq text start index) runs))
               (incf index))
        finally (return (nreverse runs))))

(defun %code-needs-extra-space-p (content)
  "turndown's code extra-space test, `/^`|^ .*?[^ ].* $|`$/'."
  (or (and (plusp (length content)) (char= (char content 0) #\`))
      (and (plusp (length content)) (char= (char content (1- (length content))) #\`))
      (and (>= (length content) 2)
           (char= (char content 0) #\Space)
           (char= (char content (1- (length content))) #\Space)
           (some (lambda (c) (not (char= c #\Space))) content))))

(defun %inline-code (content)
  "The inline-code replacement for CONTENT."
  (if (zerop (length content))
      ""
      (let* ((content (%collapse-code-newlines content))
             (extra (if (%code-needs-extra-space-p content) " " ""))
             (delimiter "`"))
        (loop while (member delimiter (%backtick-runs content) :test #'string=)
              do (setf delimiter (concatenate 'string delimiter "`")))
        (concatenate 'string delimiter extra content extra delimiter))))

(defun %clean-attribute (attribute)
  "turndown's `cleanAttribute': collapse newline runs in an attribute value."
  (if (or (null attribute) (zerop (length attribute)))
      ""
      (let ((result (%js-trim attribute)))
        (with-output-to-string (out)
          (loop with index = 0
                while (< index (length result))
                do (if (char= (char result index) #\Newline)
                       (progn (write-char #\Newline out)
                              (loop while (and (< index (length result))
                                               (%ws-p (char result index)))
                                    do (incf index)))
                       (progn (write-char (char result index) out) (incf index))))))))

(defun %escape-link-destination (destination)
  "turndown's `escapeLinkDestination'."
  (let* ((escaped (with-output-to-string (out)
                    (loop for c across destination
                          do (if (member c '(#\< #\> #\( #\)) :test #'char=)
                                 (progn (write-char #\\ out) (write-char c out))
                                 (write-char c out)))))
         (spaced (find #\Space escaped)))
    (if spaced (concatenate 'string "<" escaped ">") escaped)))

(defun %escape-link-title (title)
  "turndown's `escapeLinkTitle'."
  (%string-replace-char title #\" "\\\""))

(defun %clean-link-title (title)
  "The title part of a link or image, `\" ...\"' when the title is non-empty."
  (let ((clean (%clean-attribute title)))
    (if (plusp (length clean))
        (concatenate 'string " \"" (%escape-link-title clean) "\"")
        "")))

(defun %table-skip-empty-header (table)
  "The empty Markdown header GFM adds when a table lacks a divider row."
  (let ((column-count (loop for row in (%table-rows table)
                            maximize (length (%cells row)))))
    (if (plusp column-count)
        (concatenate 'string
                     "|"
                     (let ((out (make-string 0)))
                       (dotimes (i column-count) (setf out (concatenate 'string out "     |")))
                       (concatenate 'string out (string #\Newline) "|"))
                     (with-output-to-string (s)
                       (dotimes (i column-count)
                         (format s " ~a |"
                                 (%border-for-alignment (%column-alignment table i))))))
        "")))

(defun %cell-alignment (cell)
  "CELL's alignment as GFM spells it, or the empty string when it states none."
  (let* ((align (plump:get-attribute cell "align"))
         (style (%style-property cell "text-align"))
         (alignment (string-downcase (if (and align (plusp (length align))) align (or style "")))))
    (if (member alignment '("left" "right" "center") :test #'equal)
        alignment
        "")))

(defun %border-for-alignment (alignment)
  "The GFM separator marker for ALIGNMENT, or the unmarked `---'."
  (cond ((equal alignment "left") ":---")
        ((equal alignment "right") "---:")
        ((equal alignment "center") ":---:")
        (t "---")))

(defun %table-border (cell)
  "Map an HTML table-cell alignment to the GFM separator marker."
  (%border-for-alignment (%cell-alignment cell)))

(defun %column-alignment (table column-index)
  "The alignment COLUMN-INDEX wins across TABLE's rows, or the empty string.

The original's `getColumnAlignment': every row holding a cell in that column votes
with its own alignment, the running leader changes only when a count strictly
EXCEEDS the leader's, and the empty string leads from the start — so a column no row
marks stays unmarked.  Reading only the first row, as this port did, lost the
alignment of a headerless table whose marks sit on the later rows."
  (let ((votes (list (cons "left" 0) (cons "right" 0) (cons "center" 0) (cons "" 0)))
        (leader ""))
    (dolist (row (%table-rows table))
      (let ((cell (nth column-index (%cells row))))
        (when cell
          (let ((alignment (%cell-alignment cell)))
            (incf (cdr (assoc alignment votes :test #'equal)))
            (when (> (cdr (assoc alignment votes :test #'equal))
                     (cdr (assoc leader votes :test #'equal)))
              (setf leader alignment))))))
    leader))

(defun %contains-table-p (node)
  "Whether NODE has a descendant `table'."
  (%descendant-has-tag-p node '("table")))

(defun %table-should-be-skipped-p (table)
  "Whether GFM renders TABLE's cells one after the other instead of as a table."
  (let ((rows (%table-rows table)))
    (or (null rows)
        (and (= 1 (length rows)) (<= (length (%cells (first rows))) 1))
        (%contains-table-p table))))

(defun %table-should-be-html-p (table)
  "Whether GFM keeps TABLE as HTML rather than Markdown."
  (%descendant-has-tag-p table '("ul" "ol" "h1" "h2" "h3" "h4" "h5" "h6" "hr" "blockquote")))

(defun %gfm-table (content node)
  "GFM's `table' replacement over the already-rendered CONTENT."
  (if (%table-should-be-html-p node)
      (let ((html (plump:serialize node nil)))
        (concatenate 'string (string #\Newline) (string #\Newline)
                     "<div class=\"joplin-table-wrapper\">" html "</div>"
                     (string #\Newline) (string #\Newline)))
      (if (%table-should-be-skipped-p node)
          content
          (let* ((content (%collapse-newline-runs content))
                 (trimmed (%js-trim content))
                 (lines (loop with start = 0
                              for position = (position #\Newline trimmed :start start)
                              collect (subseq trimmed start position)
                              while position
                              do (setf start (1+ position))))
                 (second-line (and (>= (length lines) 2) (nth 1 lines)))
                 (second-is-divider (and second-line
                                         (or (search "| ---" second-line)
                                             (search "| :---" second-line))))
                 (empty-header (if second-is-divider "" (%table-skip-empty-header node)))
                 (caption-node (%first-descendant-tag node "caption"))
                 (caption-text (if caption-node (%node-text caption-node) ""))
                 (caption (if (plusp (length caption-text))
                              (concatenate 'string caption-text (string #\Newline) (string #\Newline))
                              ""))
                 (table-content (string-left-trim +js-whitespace+
                                                  (concatenate 'string empty-header content))))
            (concatenate 'string (string #\Newline) (string #\Newline)
                         caption table-content (string #\Newline) (string #\Newline))))))

(defun %list-rule (content node)
  "turndown's `list' replacement."
  (let ((parent (%parent node)))
    (if (and (equal "li" (%tag parent)) (eq node (%last-element parent)))
        (concatenate 'string (string #\Newline) content)
        (concatenate 'string (string #\Newline) (string #\Newline) content
                     (string #\Newline) (string #\Newline)))))

(defun %list-item (content node)
  "turndown's `listItem' replacement."
  (let* ((parent (%parent node))
         (prefix
           (if (equal "ol" (%tag parent))
               (let* ((start (plump:get-attribute parent "start"))
                      (index (%element-index node)))
                 (format nil "~d.  "
                         (if (and start (plusp (length start)))
                             (+ (parse-integer start :junk-allowed t) index)
                             (1+ index))))
               (concatenate 'string +bullet-list-marker+ "   ")))
         (is-paragraph (and (plusp (length content))
                            (char= (char content (1- (length content))) #\Newline)))
         (content (concatenate 'string (%trim-newlines content)
                               (if is-paragraph (string #\Newline) "")))
         (content (with-output-to-string (out)
                    (loop for c across content
                          do (write-char c out)
                             (when (char= c #\Newline)
                               (dotimes (i (length prefix)) (write-char #\Space out))))))
         (suffix (if (%neighbour node 1) (string #\Newline) "")))
    (concatenate 'string prefix content suffix)))

(defun %blockquote (content)
  "turndown's `blockquote' replacement."
  (let* ((trimmed (%trim-newlines content))
         (prefixed (with-output-to-string (out)
                     (loop with start = 0
                           for position = (position #\Newline trimmed :start start)
                           do (write-string "> " out)
                              (write-string (subseq trimmed start position) out)
                              (when position (write-char #\Newline out))
                           while position
                           do (setf start (1+ position))))))
    (concatenate 'string (string #\Newline) (string #\Newline) prefixed
                 (string #\Newline) (string #\Newline))))

(defun %heading (content node)
  "turndown's `heading' replacement with `headingStyle: atx'."
  (let ((level (digit-char-p (char (%tag node) 1))))
    (concatenate 'string (string #\Newline) (string #\Newline)
                 (make-string level :initial-element #\#) " " content
                 (string #\Newline) (string #\Newline))))

(defun %inline-link (content node)
  "turndown's `inlineLink' replacement."
  (concatenate 'string "[" content "]("
               (%escape-link-destination (plump:get-attribute node "href"))
               (%clean-link-title (plump:get-attribute node "title"))
               ")"))

(defun %image (node)
  "turndown's `image' replacement."
  (let ((alt (%escape-markdown (%clean-attribute (plump:get-attribute node "alt"))))
        (src (%escape-link-destination (or (plump:get-attribute node "src") ""))))
    (if (plusp (length src))
        (concatenate 'string "![" alt "](" src
                     (%clean-link-title (plump:get-attribute node "title")) ")")
        "")))

;;; ---------------------------------------------------------------------------
;;; Rule selection and application
;;; ---------------------------------------------------------------------------

(defun %rule-for (node)
  "The rule NODE matches, in turndown's rule order."
  (let ((tag (%tag node)))
    (cond
      ((equal tag "tr") :table-row-custom)
      ((member tag '("th" "td") :test #'string=) :table-cell-custom)
      ((%remove-non-visible-p node) :remove)
      ((%task-list-item-p node) :task-list-item)
      ((member tag '("thead" "tbody" "tfoot") :test #'string=) :table-section)
      ((member tag '("colgroup" "col") :test #'string=) :table-colgroup)
      ((equal tag "caption") :table-caption)
      ((equal tag "table") :table)
      ((member tag '("del" "s" "strike") :test #'string=) :strikethrough)
      ((%highlighted-code-block-p node) :highlighted-code-block)
      ((equal tag "p") :paragraph)
      ((equal tag "br") :line-break)
      ((member tag '("h1" "h2" "h3" "h4" "h5" "h6") :test #'string=) :heading)
      ((equal tag "blockquote") :blockquote)
      ((member tag '("ul" "ol") :test #'string=) :list)
      ((equal tag "li") :list-item)
      ((%fenced-code-block-p node) :fenced-code-block)
      ((equal tag "hr") :horizontal-rule)
      ((and (equal tag "a")
            (let ((href (plump:get-attribute node "href")))
              (and href (plusp (length href)))))
       :inline-link)
      ((member tag '("em" "i") :test #'string=) :emphasis)
      ((member tag '("strong" "b") :test #'string=) :strong)
      ((%inline-code-p node) :code)
      ((equal tag "img") :image)
      (t :default))))

(defun %apply-rule (rule content node)
  "The replacement RULE produces for CONTENT and NODE."
  (case rule
    (:table-row-custom
     (let* ((border (if (%is-table-heading-row node)
                        (with-output-to-string (out)
                          (loop for cell in (%cells node)
                                for index from 0
                                do (write-string (%render-table-cell (%table-border cell) index) out)))
                        "")))
       (concatenate 'string (string #\Newline) content
                    (if (plusp (length border))
                        (concatenate 'string (string #\Newline) border)
                        ""))))
    (:table-cell-custom (%render-table-cell content (%element-child-index node)))
    (:remove "")
    (:task-list-item (%task-list-item node))
    (:table-section content)
    (:table-colgroup "")
    (:table-caption "")
    (:table (%gfm-table content node))
    (:strikethrough (concatenate 'string "~~" content "~~"))
    (:highlighted-code-block (%highlighted-code-block node))
    (:paragraph (concatenate 'string (string #\Newline) (string #\Newline) content
                             (string #\Newline) (string #\Newline)))
    (:line-break (concatenate 'string +line-break+ (string #\Newline)))
    (:heading (%heading content node))
    (:blockquote (%blockquote content))
    (:list (%list-rule content node))
    (:list-item (%list-item content node))
    (:fenced-code-block (%fenced-code-block node))
    (:horizontal-rule (concatenate 'string (string #\Newline) (string #\Newline)
                                   +horizontal-rule+
                                   (string #\Newline) (string #\Newline)))
    (:inline-link (%inline-link content node))
    (:emphasis (if (zerop (length (%js-trim content)))
                   ""
                   (concatenate 'string +em-delimiter+ content +em-delimiter+)))
    (:strong (if (zerop (length (%js-trim content)))
                 ""
                 (concatenate 'string +strong-delimiter+ content +strong-delimiter+)))
    (:code (%inline-code content))
    (:image (%image node))
    (:blank (if (%block-p node)
                (concatenate 'string (string #\Newline) (string #\Newline))
                ""))
    (:default (if (%block-p node)
                  (concatenate 'string (string #\Newline) (string #\Newline) content
                               (string #\Newline) (string #\Newline))
                  content))))

(defun %replacement-for-node (node)
  "One element's replacement, with its flanking whitespace, `replacementForNode'."
  (let ((content (%process node)))
    (multiple-value-bind (leading trailing) (%flanking-whitespace node)
      (when (or (plusp (length leading)) (plusp (length trailing)))
        (setf content (%js-trim content)))
      (let ((rule (if (%is-blank node) :blank (%rule-for node))))
        (concatenate 'string leading (%apply-rule rule content node) trailing)))))

(defun %leading-newline-count (text)
  "How many newlines TEXT begins with."
  (loop for index from 0 below (length text)
        while (char= (char text index) #\Newline)
        count 1))

(defun %trailing-newline-count (text)
  "How many newlines TEXT ends with."
  (loop for index downfrom (1- (length text)) to 0
        while (char= (char text index) #\Newline)
        count 1))

(defun %process (node)
  "The markdown text of NODE's children, turndown's `process'.

The `join' rule trims the output's trailing newlines and the replacement's
leading ones, inserts up to two newlines, and appends.  The accumulator is a
growable character buffer with the output's trailing-newline count kept beside
it, so a node with very many children does not copy the output once per child."
  (let ((buffer (make-array 64 :adjustable t :fill-pointer 0 :element-type 'character))
        (trailing 0))
    (flet ((append-text (text)
             (loop for character across text do (vector-push-extend character buffer))))
      (loop for child across (plump:children node)
            do (let ((replacement
                       (cond ((plump:text-node-p child)
                              (if (%code-context-p child)
                                  (plump:text child)
                                  (%escape-markdown (plump:text child))))
                             ((plump:element-p child) (%replacement-for-node child))
                             (t ""))))
                 (let* ((leading (%leading-newline-count replacement))
                        (trimmed (subseq replacement leading))
                        (separator (min (max trailing leading) 2)))
                   (decf (fill-pointer buffer) trailing)
                   (loop repeat separator do (vector-push-extend #\Newline buffer))
                   (append-text trimmed)
                   (setf trailing (%trailing-newline-count trimmed))))))
    (coerce buffer 'string)))

(defun html-to-markdown (html)
  "Convert HTML to Markdown with the options the original fixes."
  (let* ((root (plump:parse html))
         (*child-index* (make-hash-table :test #'eq)))
    (%collapse-whitespace root)
    (%index-tree root *child-index*)
    (%post-process (%process root))))

;;; ---------------------------------------------------------------------------
;;; The conversion-depth preflight
;;; ---------------------------------------------------------------------------

(defun %tag-boundary-p (text index)
  "Whether the character after a raw-text end-tag name can end it."
  (or (>= index (length text))
      (let ((character (char text index)))
        (or (char= character #\>)
            (char= character #\/)
            (%ws-p character)))))

(defun %find-raw-text-end (lower name from)
  "Find the matching raw-text end tag without interpreting markup-like body text."
  (let ((prefix (concatenate 'string "</" name)))
    (loop with candidate = (search prefix lower :start2 from)
          while candidate
          do (if (%tag-boundary-p lower (+ candidate (length prefix)))
                 (return candidate)
                 (setf candidate (search prefix lower :start2 (+ candidate (length prefix)))))
          finally (return nil))))

(defun exceeds-conversion-depth (html)
  "Whether HTML's lexical element stack crosses +MAX-CONVERSION-DEPTH+.

The single pass ignores closing tags inside comments, skips raw-text bodies,
respects quoted `>' characters, and only accepts a closing tag for the current
element; malformed input therefore over-counts rather than hiding nesting."
  (let ((lower (string-downcase html))
        (length (length html))
        (open '())
        (offset 0)
        (in-comment nil))
    (loop
      (when (>= offset length) (return nil))
      (block continue
        (let ((start (position #\< html :start offset)))
          (when in-comment
            (let ((end (search "-->" html :start2 offset)))
              (when (and end (or (null start) (< end start)))
                (setf in-comment nil offset (+ end 3))
                (return-from continue))))
          (when (null start) (return nil))
          (when (and (not in-comment)
                     (<= (+ start 4) length)
                     (string= html "<!--" :start1 start :end1 (+ start 4)))
            (setf in-comment t offset (+ start 4))
            (return-from continue))
          (let ((cursor (1+ start)))
            (let ((closing (and (< cursor length) (char= (char html cursor) #\/))))
              (when closing (incf cursor))
              (let ((name-start cursor))
                (loop while (and (< cursor length) (%name-character-p (char html cursor)))
                      do (incf cursor))
                (if (or (= cursor name-start)
                        (not (%alpha-character-p (char html name-start))))
                    (setf offset (1+ start))
                    (let* ((name (subseq lower name-start cursor))
                           (quote nil))
                      (loop while (< cursor length)
                            do (let ((character (char html cursor)))
                                 (incf cursor)
                                 (cond (quote (when (char= character quote) (setf quote nil)))
                                       ((or (char= character #\") (char= character #\'))
                                        (setf quote character))
                                       ((char= character #\>) (return)))))
                      (if (not (char= (char html (1- cursor)) #\>))
                          (return nil)
                          (progn
                            (if closing
                                (when (and (not in-comment) (equal name (car (last open))))
                                  (pop open))
                                (let ((last-index (- cursor 2)))
                                  (loop while (and (>= last-index 0)
                                                   (%ws-p (char html last-index)))
                                        do (decf last-index))
                                  (when (and (not (member name +void-elements+ :test #'string=))
                                             (not (and (>= last-index 0)
                                                       (char= (char html last-index) #\/))))
                                    (push name open)
                                    (when (> (length open) +max-conversion-depth+)
                                      (return t))
                                    (when (and (not in-comment)
                                               (member name +raw-text-elements+ :test #'string=))
                                      (let ((end (%find-raw-text-end lower name cursor)))
                                        (when (null end) (return nil))
                                        (setf offset end)
                                        (return-from continue))))))
                            (setf offset cursor))))))))))
      )))
