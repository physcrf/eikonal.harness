;;;; catalog.lisp --- the catalog vocabulary, identity, and the gesture scan
;;;;
;;;; Ports the parts of the original's `tool-skill.spec.ts' that can be reached
;;;; without a deployment: the description bound, the entry projection, the
;;;; rendered frames, the identity digest, the refusal of a malformed durable
;;;; record, and the `/name' gesture scan.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The digest is asserted by its two behaviours, not by its hex
;;;;     The original's case can compute the expected SHA-256 because Node
;;;;     offers one.  The port has none — see src/catalog.lisp — so the case
;;;;     asserts what the digest is FOR: the same entries collide and a changed
;;;;     description does not.
;;;;   A record is spelled with this port's keys
;;;;     The malformed-record case covers a source that is not a catalog at all,
;;;;     an entries member that is not an array, and entries that fail admission,
;;;;     which are the arms the original reaches.  A record spelled with another
;;;;     writer's string keys lands on the same arm here, because the port reads
;;;;     its own keyword keys — recorded in src/catalog.lisp.

(in-package #:eikonal.harness.native.tool-skill/tests)

(in-suite tool-skill-suite)

(defun make-skill-summary-for (name description)
  "One winning summary built the way the catalog reads it."
  (eikonal.harness.native.skill:make-skill-summary
   :name name
   :description description
   :invocation (make-skill-invocation-policy)
   :source "test"
   :provider "memory"))

;;; ---------------------------------------------------------------------------
;;; The description bound
;;; ---------------------------------------------------------------------------

(test normalizes-and-truncates-a-catalog-description
  ;; Runs of whitespace collapse to one space and the ends are trimmed, so a
  ;; description may be wrapped across lines in its source and still read as one.
  (is (equal "one two three"
             (catalog-description
              (format nil "  one ~C~C two   three  " #\Newline #\Tab)
              500)))
  (is (equal "a b" (catalog-description "a b" 3)))
  ;; Past the bound the last three characters make room for the ellipsis, so the
  ;; rendered line is exactly the bound long.
  (is (equal "abcde..." (catalog-description "abcdefghij" 8)))
  (is (equal 8 (length (catalog-description "abcdefghij" 8))))
  ;; A bound of exactly three leaves nothing but the ellipsis.
  (is (equal "..." (catalog-description "abcdefghij" 3))))

;;; ---------------------------------------------------------------------------
;;; Entries and the rendered frames
;;; ---------------------------------------------------------------------------

(defun entry-names (entries)
  "ENTRIES' names, in order."
  (loop for entry across entries collect (getf entry :name)))

(test projects-the-published-entries-from-the-winning-summaries
  (let* ((skills (vector (make-skill-summary-for "b-skill" "Second")
                         (make-skill-summary-for "a-skill" "First")))
         (entries (catalog-source-entries skills 500)))
    (is (equal '("b-skill" "a-skill") (entry-names entries)))
    (is (equal '("Second" "First")
               (loop for entry across entries collect (getf entry :description))))))

(test renders-a-first-catalog-with-its-framing-and-one-line-per-entry
  (let* ((entries #((:name "demo-skill" :description "Do the demo.")))
         (message (render-catalog-message entries))
         (text (catalog-text message)))
    (is (eq :skill-catalog (message-source-kind (message-source message))))
    (is (search "<available_skills>" text))
    (is (search "- `demo-skill`: Do the demo." text))
    (is (search "call the `skill` tool with the exact skill name" text))
    ;; A first publication carries no update marker.
    (is (null (getf (message-source message) :update)))
    ;; The source records exactly what was rendered, for the reader that must
    ;; not re-parse the block.
    (is (equalp entries (getf (message-source message) :entries)))))

(test renders-a-replacement-catalog-with-its-own-closing-paragraph
  (let* ((entries #((:name "demo-skill" :description "Do the demo.")))
         (text (catalog-text (render-catalog-update entries))))
    (is (search "This complete catalog replaces every earlier available-skills list" text))
    (is (search "Use only names in this replacement catalog." text))
    (is (null (search "No skills are currently available" text))))

  ;; An empty replacement has to say so, or a model holding the earlier list
  ;; keeps reaching for names the session no longer answers.
  (let* ((text (catalog-text (render-catalog-update #()))))
    (is (search "No skills are currently available through the `skill` tool." text))
    (is (search "Do not use names from earlier skill catalogs." text))
    ;; The empty catalog states its own second sentence, not the replacement one.
    (is (search "A user may still invoke a skill directly" text))
    (is (null (search "do not call the `skill` tool again" text)))))

;;; ---------------------------------------------------------------------------
;;; Identity
;;; ---------------------------------------------------------------------------

(test the-digest-identifies-the-entry-list
  (let ((entries #((:name "a" :description "One")
                   (:name "b" :description "Two"))))
    ;; The same list always digests alike, and a changed description does not.
    (is (equal (digest-catalog-entries entries) (digest-catalog-entries entries)))
    (is (not (equal (digest-catalog-entries entries)
                    (digest-catalog-entries #((:name "a" :description "One")
                                              (:name "b" :description "Three"))))))
    ;; Every separator is itself a legal description character, so the pair
    ;; boundary must survive quoting: two entries whose fields, joined naively by
    ;; newlines, would spell one entry must not collide.
    (is (not (equal (digest-catalog-entries #((:name "a" :description "x")
                                              (:name "b" :description "y")))
                    (digest-catalog-entries
                     #((:name "a" :description (format nil "x~%b~%y")))))))))

;;; ---------------------------------------------------------------------------
;;; Reading a record back
;;; ---------------------------------------------------------------------------

(test reads-back-only-a-well-formed-entry-list
  (is (equalp #((:name "a" :description "d"))
              (read-catalog-entries (list :kind :skill-catalog
                                          :entries #((:name "a" :description "d"))))))
  ;; An empty list is readable and means "nothing is available".
  (is (equalp #() (read-catalog-entries (list :kind :skill-catalog :entries #()))))
  ;; Anything else is not this plugin's catalog.
  (is (null (read-catalog-entries (list :kind :user))))
  (is (null (read-catalog-entries (list :kind :skill-catalog :entries '(:name "a")))))
  (is (null (read-catalog-entries (list :kind :skill-catalog :entries "not an array"))))
  (is (null (read-catalog-entries (list :kind :skill-catalog
                                        :entries #((:name 1 :description "d"))))))
  (is (null (read-catalog-entries (list :kind :skill-catalog
                                        :entries #((:name "" :description "d"))))))
  (is (null (read-catalog-entries (list :kind :skill-catalog
                                        :entries #((:name "a" :description 7)))))))

;;; ---------------------------------------------------------------------------
;;; The gesture scan
;;; ---------------------------------------------------------------------------

(defun gestures (text &key (kind :user))
  "The gesture names one message of TEXT claims, from a source of KIND."
  (invoked-skill-names
   (vector (create-user-message (vector (list :type :text :text text))
                                (list :kind kind)))))

(test recognizes-a-leading-and-a-mid-sentence-gesture
  (is (equal '("demo") (gestures "/demo")))
  (is (equal '("demo") (gestures "/demo do the thing")))
  (is (equal '("demo") (gestures "please /demo now")))
  (is (equal '("demo-skill") (gestures "please /demo-skill now")))
  (is (equal '("a" "b") (gestures "/a then /b"))))

(test keeps-paths-fractions-and-broken-boundaries-out
  ;; A second `/' or any non-boundary character breaks the match.
  (is (null (gestures "look at /usr/bin")))
  (is (null (gestures "the ratio 5/8 holds")))
  (is (null (gestures "a/B is not a gesture")))
  ;; The token must end at a boundary, so a longer path is not a gesture.
  (is (null (gestures "/demo/refs")))
  (is (null (gestures "foo/demo"))))

(test deduplicates-repeated-gestures-in-first-seen-order
  (is (equal '("a" "b") (gestures "/a /b /a")))
  (is (equal '("b" "a") (gestures "/b then /a then /b"))))

(test scans-only-text-blocks-of-direct-user-input
  ;; Only `:USER' sources are scanned: external text cannot forge the gesture.
  (is (null (gestures "/demo" :kind :plugin)))
  (is (null (gestures "/demo" :kind :model)))
  ;; A non-text block beside the text does not stop the text from being scanned.
  (is (null (invoked-skill-names
             (vector (create-user-message (vector (list :type :image :source "x"))
                                          (list :kind :user))))))
  (is (equal '("demo")
             (invoked-skill-names
              (vector (create-user-message
                       (vector (list :type :image :source "x")
                               (list :type :text :text "/demo"))
                       (list :kind :user)))))))
