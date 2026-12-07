;;;; types.lisp --- the shapes the machinery is written in
;;;;
;;;; Port of packages/session/session-format/src/types.ts.
;;;;
;;;; Upstream this file is types only: interfaces and aliases, with no runtime
;;;; presence at all.  Here the shapes are real, because two things a TypeScript
;;;; interface does at compile time have to be done by a value.  A caller has to
;;;; construct a migration, a codec, a row decoder, or an encoder, and a
;;;; structure is how this port hands over a declaration with functions in it —
;;;; the same shape EIKONAL.HARNESS.SESSION.SESSION-PROJECTION's projection definition and
;;;; EIKONAL.HARNESS.SPILL.SPILL's save request take.  And the two operations a migration
;;;; context answers have to be dispatchable on whatever object is handed in, so
;;;; they are generic functions with one method per kind of context.
;;;;
;;;; The shapes and what this port spells each with:
;;;;
;;;;   header, event      plists; EIKONAL.HARNESS.CORE.SESSION's TYPES.LISP writes both out.
;;;;   artifact           `(:header H :inherited-event-count N :events #(…))',
;;;;                      which is also what a restorer answers.
;;;;   read result        one plist with the discriminant first —
;;;;                      `(:status :current|:migration-required|:unsupported|
;;;;                      :malformed :stored-version N :target-version N
;;;;                      [:header H | :reason "…"])' — because a Common Lisp
;;;;                      reader switches on a keyword, not on which member is
;;;;                      present.  `:stored-version' is absent from the
;;;;                      `malformed' result of a header that never yielded one.
;;;;   stage input        `(:source-header H :target-header H
;;;;                      :source-inherited-event-count N|nil
;;;;                      :source-kind :decoded|:transformed)'.
;;;;   recovery           :STRICT or :RECOVERABLE.
;;;;   validation         :TRANSFORMED or :CURRENT.
;;;;   restore options    `(:recovery … :validation …)'.
;;;;   options            a lambda list; see CREATE-SESSION-FORMAT-CHAIN and
;;;;                      CREATE-SESSION-FORMAT-CATALOG.
;;;;
;;;; What is not ported.  The JSON value types — `SessionFormatJsonPrimitive',
;;;; `SessionFormatJsonValue', `SessionFormatJsonObject' — have no counterpart:
;;;; EIKONAL.HARNESS.UTIL.VALUES is the one judgement this port makes about what survives a
;;;; JSON round trip, and a header or an event is a plist.  `SessionFormatAccess'
;;;; and its neighbours in the persistence package are the same story there.
;;;;
;;;; One slot deserves its own word.  `headerInheritedEventCount' is
;;;; `number | undefined' upstream and `NIL' here, because a cut may be unknown
;;;; until EOF and zero is a legal cut: absent is NIL and a stated zero is zero.

(in-package #:eikonal.harness.session.session-format)

;;; ---------------------------------------------------------------------------
;;; The sink protocol
;;; ---------------------------------------------------------------------------
;;; A migration context is what a decoder emits into and what a compiled stage
;;; transforms into.  Upstream it is an interface with two methods, implemented
;;; by the event collector, by one link of a compiled chain, and by the compiled
;;; stream itself; a Common Lisp interface is a generic function, and each of
;;; those three supplies a method.

(defgeneric emit-event (sink event)
  (:documentation
   "Deliver one settled event to SINK before returning.

SINK is a migration context: the collector a restore ends in, one link of a
compiled chain, or a compiled stream.  Delivery is synchronous, which is what
lets a stage's state stay bounded: nothing is queued behind the call."))

(defgeneric emit-run (sink run)
  (:documentation
   "Deliver one compact event run to SINK before returning.

A run is passed on unexpanded so a stage that knows its type can consume it
without building the intermediate array of events.  A context that cannot handle
one expands it; see the collector's method."))

;;; ---------------------------------------------------------------------------
;;; A codec-owned compact run
;;; ---------------------------------------------------------------------------

(defstruct session-format-event-run
  "One compact run of events a codec may emit instead of expanding them.

RUN-TYPE is the codec's own name for the run, FIRST-SEQ the sequence number of
its first event, and EVENT-COUNT how many events it stands for.  EXPAND is a
function of no arguments answering those events as a sequence; a stage with no
handler for RUN-TYPE calls it, which is the only way a run is ever expanded."
  (run-type nil)
  (first-seq nil)
  (event-count nil)
  (expand nil))

;;; ---------------------------------------------------------------------------
;;; One adjacent migration and its stage
;;; ---------------------------------------------------------------------------

(defstruct session-format-migration
  "One named exact adjacent conversion, as a caller declares it.

NAME is the edge's own label and appears in every refusal it causes.  FROM-VERSION
and TO-VERSION must be adjacent; DEFINE-SESSION-FORMAT-MIGRATION is what checks
that, and the chain calls it on every declaration it is given.

MIGRATE-HEADER converts one header without reading event bodies, and is called as
(FUNCALL … HEADER); it must answer a header of TO-VERSION.  CREATE-STAGE builds
the stateful body stage for one source artifact from a stage-input plist and is
called as (FUNCALL … INPUT).  VALIDATE-TARGET-HEADER refuses, by signalling, any
header the adjacent target writer cannot emit."
  (name nil)
  (from-version nil)
  (to-version nil)
  (migrate-header nil)
  (create-stage nil)
  (validate-target-header nil))

(defstruct session-format-migration-stage
  "One stateful adjacent body stage, built by MIGRATION's CREATE-STAGE.

HEADER-INHERITED-EVENT-COUNT is the target cut when it is unchanged and known
before EOF, or NIL when it is not; a stated one must equal what FINISH answers.

TRANSFORM-EVENT and TRANSFORM-RUN are called as (FUNCALL … SOURCE-SINK), where
SOURCE is one event or one run of the source artifact and SINK is the downstream
context; both must emit every settled target item before returning.  FINISH emits
the trailing target items and answers the exact target inherited cut."
  (header-inherited-event-count nil)
  (transform-event nil)
  (transform-run nil)
  (finish nil))

;;; ---------------------------------------------------------------------------
;;; One physical codec
;;; ---------------------------------------------------------------------------

(defstruct session-format-codec
  "One physical JSON codec, frozen with one released Session format.

VERSION is the format version this codec reads.  DECODE-HEADER converts one
physical header into body-independent logical metadata and is called as
(FUNCALL … HEADER-VALUE).  CREATE-DECODER builds the stateful row decoder and is
called as (FUNCALL … HEADER-VALUE RECOVERY), where RECOVERY is :STRICT or
:RECOVERABLE."
  (version nil)
  (decode-header nil)
  (create-decoder nil))

(defstruct session-format-artifact-decoder
  "One stateful physical-row decoder, built by a codec's CREATE-DECODER.

HEADER is the decoded logical header, available before any row is read.
HEADER-INHERITED-EVENT-COUNT is the inherited cut known before body decoding, or
NIL when this format derives it at EOF.

DECODE-ROW is called as (FUNCALL … ROW-VALUE SINK) in file order and must emit
each settled event or compact run synchronously.  FINISH is called as
(FUNCALL … SINK), emits any trailing items, and answers the exact inherited cut."
  (header nil)
  (header-inherited-event-count nil)
  (decode-row nil)
  (finish nil))

(defstruct session-format-current-encoder
  "The stateless physical record encoder for the installed current format.

ENCODE-HEADER is called as (FUNCALL … HEADER INHERITED-EVENT-COUNT) and answers
the physical header record; ENCODE-EVENT is called as (FUNCALL … EVENT) and
answers one physical record.  Neither may materialize an artifact-sized array."
  (encode-header nil)
  (encode-event nil))

;;; ---------------------------------------------------------------------------
;;; The compiled chain and its stream
;;; ---------------------------------------------------------------------------

(defstruct (session-format-chain (:constructor %make-session-format-chain))
  "A compiled unique adjacent migration plan.

CURRENT-VERSION is the version every supported header migrates to.  MIGRATIONS
holds exactly one validated migration per adjacent version pair, ascending, so
the plan for a stored version is a suffix of it.  RESTORE-CURRENT-HEADER is the
caller's current-format header restorer, called last by MIGRATE-HEADER.

Built only by CREATE-SESSION-FORMAT-CHAIN, which is what validates the plan: a
chain assembled any other way could hold a gap the plan cannot express."
  (current-version 0)
  (migrations (vector))
  (restore-current-header nil))

(defstruct (session-format-migration-stream (:constructor %make-session-format-migration-stream))
  "One composed migration chain, which emits settled current events to its owner.

HEADER is the migrated logical header.  STAGES holds the compiled links in
ascending order and INPUT is the link the caller emits into — the first link, or
the caller's own sink when no migration was needed.  FINISH settles every link
and answers the exact current inherited cut."
  (header nil)
  (source-inherited-event-count nil)
  (stages (vector))
  (input nil))

;;; ---------------------------------------------------------------------------
;;; The catalog and its restore
;;; ---------------------------------------------------------------------------

(defstruct (session-format-catalog (:constructor %make-session-format-catalog))
  "Build-static physical dispatch and the adjacent migration catalog.

CHAIN is the compiled plan, CODECS holds one codec per supported version,
CURRENT-ENCODER is the installed format's record encoder, and the two restorers
are the caller's artifact validators: RESTORE-CURRENT validates a current
artifact, RESTORE-TRANSFORMED-CURRENT validates one a migration produced.

Built only by CREATE-SESSION-FORMAT-CATALOG, which is what proves the codec table
is complete."
  (chain nil)
  (codecs nil)
  (current-encoder nil)
  (restore-current nil)
  (restore-transformed-current nil))

(defstruct (session-format-restore (:constructor %make-session-format-restore))
  "One caller-owned physical-row restore, whose final value is a current artifact.

HEADER is the current logical header, available before body decoding.  DECODER is
the codec's row decoder and COLLECTOR the sink its events land in.  MIGRATION is
the compiled stream for a historical artifact and NIL for a current one, which is
the one branch this port merges the original's two restore classes into: the two
differ only in whether a stream sits between the decoder and the collector.

SOURCE-VERSION is the stored format version, which only a migration refusal needs
to name, and RESTORE-ARTIFACT is the validator to apply at FINISH — the current
one for `:validation :current', the transformed one for `:validation
:transformed' when a migration ran."
  (header nil)
  (decoder nil)
  (source-inherited-event-count nil)
  (collector nil)
  (migration nil)
  (restore-artifact nil)
  (validation nil)
  (source-version nil)
  (current-version nil))
