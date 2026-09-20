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

(defpackage #:cosmokit
  (:use #:cl)
  (:export
   ;; misc
   #:is-nullable #:is-plain-object #:plist-value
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