;;;; package.lisp --- package definition
;;;;
;;;; The names below are the Cosmokit exports Schemastery reads, plus the one
;;;; internal predicate its object handling needs, plus the Time members the
;;;; console logger exporter reads.  The rest of Cosmokit, the array and string
;;;; modules, waits for a caller.
;;;;
;;;; PLIST-VALUE is an addition.  Cosmokit reads object fields by name in
;;;; DEEP-EQUAL, PICK and FILTER-KEYS, which JavaScript spells `data[key]` and
;;;; needs no helper for, so there is no upstream counterpart to translate.
;;;; NOW-MILLISECONDS is an addition for the same reason, standing in for the
;;;; `Date.now()` global the original calls.
;;;; EMPTY-OBJECT-P is an addition too: the port's JSON reader keeps `{}` apart
;;;; from NIL with an explicit marker, and a consumer that must accept both asks
;;;; this protocol instead of depending on that reader.  The default answers NIL;
;;;; the marker's owner registers a method.

(defpackage #:cosmokit
  (:use #:cl)
  (:export
   ;; misc
   #:is-nullable #:is-plain-object #:plist-value #:empty-object-p
   #:filter-keys #:value-map #:pick
   ;; types
   #:clone #:deep-equal
   ;; binary
   #:octet-vector
   #:binary-is-source #:binary-from-source
   #:binary-to-base64 #:binary-from-base64
   #:binary-to-hex #:binary-from-hex
   ;; time
   #:+time-millisecond+ #:+time-second+ #:+time-minute+ #:+time-hour+
   #:+time-day+ #:+time-week+
   #:now-milliseconds #:time-to-digits #:time-format #:time-template))
