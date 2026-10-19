;;;; json.lisp --- reading, writing, and the wire-object reader

(in-package #:eikonal.harness.util.json/tests)

(in-suite json-suite)

;;; ---------------------------------------------------------------------------
;;; Reading scalars
;;; ---------------------------------------------------------------------------

(test read-scalars
  ;; The atoms are jzon's: NIL is false and null is the symbol NULL, so a Lisp
  ;; truth test answers JSON's own question about a false payload.
  (is (eq 'null (json-parse "null")))
  (is (eq t (json-parse "true")))
  (is (null (json-parse "false")))
  (is (= 0 (json-parse "0")))
  (is (= 42 (json-parse "42")))
  (is (= -7 (json-parse "-7")))
  ;; jzon's number scanner answers a float for a leading minus with no fraction
  ;; and no exponent, so `-0' arrives as a minus-zero double rather than the
  ;; integer zero.  `-0' and `-0.0' are the same value to it.
  (is (eql -0.0d0 (json-parse "-0")))
  (is (string= "hello" (json-parse "\"hello\"")))
  (is (string= "" (json-parse "\"\"")))
  (is (equal '("" "a") (coerce (json-parse "[\"\",\"a\"]") 'list))))

(test read-numbers
  (is (eql 100000.0d0 (json-parse "1e5")))
  (is (eql 100000.0d0 (json-parse "1E+5")))
  (is (eql 0.0015d0 (json-parse "1.5e-3")))
  (is (eql 1.5d0 (json-parse "1.5")))
  (is (eql -0.25d0 (json-parse "-0.25")))
  ;; A literal with neither a fraction nor an exponent is an exact integer, so a
  ;; large timestamp survives the round trip a double float would round.
  (is (eql 9007199254740993 (json-parse "9007199254740993")))
  (is (typep (json-parse "1.0") 'double-float)))

(test read-whitespace
  (is (= 1 (json-parse "  1  ")))
  (is (= 1 (json-parse (format nil "~c1~c" #\Tab #\Newline))))
  (is (equal '("a" 1) (coerce (json-parse "{ \"a\" : 1 }") 'list))))

(test read-containers
  (is (same #() (json-parse "[]")))
  (is (same #(1 2 3) (json-parse "[1,2,3]")))
  (is (same '("a" 1 "b" 2) (json-parse "{\"a\":1,\"b\":2}")))
  (is (same '("a" ("b" #(1 nil))) (json-parse "{\"a\":{\"b\":[1,false]}}"))))

(test read-object-keys-are-strings
  ;; GETF walks with EQL, so a string key is unreachable through it; the reader
  ;; has to be JSON-OBJECT-FIELD, which is why the parsed key type matters.
  (let ((object (json-parse "{\"type\":\"text\"}")))
    (is (string= "type" (first object)))
    (is (string= "text" (json-object-field object "type")))))

(test read-duplicate-keys-keep-the-last
  ;; `JSON.parse` answers the last value and the key keeps its first position.
  (is (same '("a" 3 "b" 2) (json-parse "{\"a\":1,\"b\":2,\"a\":3}"))))

(test read-the-empty-object
  ;; An object is a plist and the empty plist is NIL, which is false, so the
  ;; empty object needs a value of its own; see the source file header.
  (is (eq +empty-object+ (json-parse "{}")))
  (is (not (eq +empty-object+ (json-parse "null"))))
  (is (not (eq +empty-object+ (json-parse "false"))))
  (is (json-object-p (json-parse "{}")))
  (is (not (nth-value 1 (json-object-field (json-parse "{}") "a"))))
  ;; The marker registers itself on Cosmokit's protocol, which is how a schema
  ;; resolver accepts `{}' without depending on this package.
  (is (cosmokit:empty-object-p (json-parse "{}")))
  (is (not (cosmokit:empty-object-p (json-parse "null")))))

;;; ---------------------------------------------------------------------------
;;; Reading strings
;;; ---------------------------------------------------------------------------

(test read-escapes
  (is (string= "\"" (json-parse "\"\\\"\"")))
  (is (string= "\\" (json-parse "\"\\\\\"")))
  (is (string= "/" (json-parse "\"\\/\"")))
  (is (string= (string #\Backspace) (json-parse "\"\\b\"")))
  (is (string= (string #\Page) (json-parse "\"\\f\"")))
  (is (string= (string #\Newline) (json-parse "\"\\n\"")))
  (is (string= (string #\Return) (json-parse "\"\\r\"")))
  (is (string= (string #\Tab) (json-parse "\"\\t\"")))
  (is (string= "A" (json-parse "\"\\u0041\"")))
  (is (string= (string (code-char #x20ac)) (json-parse "\"\\u20ac\"")))
  (is (string= "a/b" (json-parse "\"a\\/b\""))))

(test read-surrogate-pairs
  ;; A pair is one code point, which is what a JavaScript string holds too.
  (is (string= (string (code-char #x1f600)) (json-parse "\"\\ud83d\\ude00\"")))
  (is (string= "a😀b" (json-parse "\"a\\ud83d\\ude00b\"")))
  (is (string= (string (code-char #x10000)) (json-parse "\"\\ud800\\udc00\""))))

(test read-raw-unicode-passes-through
  (is (string= "中文" (json-parse "\"中文\"")))
  (is (string= "😀" (json-parse "\"😀\""))))

;;; ---------------------------------------------------------------------------
;;; Reading failures
;;; ---------------------------------------------------------------------------

(test read-failures
  (signals json-error (json-parse ""))
  (signals json-error (json-parse "   "))
  (signals json-error (json-parse "1 2"))
  (signals json-error (json-parse "-"))
  (signals json-error (json-parse "1."))
  (signals json-error (json-parse ".5"))
  (signals json-error (json-parse "+1"))
  (signals json-error (json-parse "01"))
  (signals json-error (json-parse "1e"))
  (signals json-error (json-parse "tru"))
  (signals json-error (json-parse "TRUE"))
  (signals json-error (json-parse "'a'"))
  (signals json-error (json-parse "\"unterminated"))
  (signals json-error (json-parse "\"\\q\""))
  (signals json-error (json-parse "\"\\u12\""))
  (signals json-error (json-parse "\"\\u12g4\""))
  (signals json-error (json-parse "[1,]"))
  (signals json-error (json-parse "[1"))
  (signals json-error (json-parse "{\"a\"}"))
  (signals json-error (json-parse "{\"a\":1,}"))
  (signals json-error (json-parse "{a:1}"))
  (signals json-error (json-parse "{\"a\":1"))
  ;; A raw control character must be escaped inside a string.
  (signals json-error (json-parse (format nil "\"a~cb\"" (code-char 1))))
  ;; SBCL's CHARACTER can hold a lone surrogate, and jzon reads one, so unlike
  ;; the hand-written reader this port no longer refuses it; writing it back
  ;; escapes it again, which is what EIKONAL.HARNESS.CORE.TOOLS quotes a Python literal with.
  (is (string= (string (code-char #xdc00)) (json-parse "\"\\udc00\"")))
  (is (string= "\"\\ud800\"" (json-stringify (string (code-char #xd800)))))
  (is (string= "\"\\udc00\"" (json-stringify (string (code-char #xdc00)))))
  (signals json-error (json-parse "\"\\ud800\""))
  (signals json-error (json-parse "\"\\ud800\\u0041\""))
  ;; `JSON.parse` answers Infinity; the values model refuses it, so this is a
  ;; failure rather than a value no writer could produce.
  (signals json-error (json-parse "1e400")))

(test read-failure-names-the-position
  (let ((condition (handler-case (json-parse "{\"a\": 1, }")
                     (json-error (condition) condition))))
    (is (typep condition 'json-error))
    (is (= 9 (json-error-position condition)))
    (is (search "at character 9" (princ-to-string condition)))))

(test read-depth-is-bounded
  ;; A deeply nested document is a clean failure rather than a Lisp stack
  ;; exhaustion, which is not recoverable in every SBCL build.
  (let ((deep (with-output-to-string (out)
                (dotimes (index 2000) (write-char #\[ out))
                (write-char #\1 out)
                (dotimes (index 2000) (write-char #\] out)))))
    (signals json-error (json-parse deep))))

;;; ---------------------------------------------------------------------------
;;; Writing
;;; ---------------------------------------------------------------------------

(test write-scalars
  (is (string= "false" (json-stringify nil)))
  (is (string= "true" (json-stringify t)))
  (is (string= "null" (json-stringify 'null)))
  (is (string= "{}" (json-stringify +empty-object+)))
  (is (string= "\"text\"" (json-stringify :text)))
  (is (string= "\"in-history\"" (json-stringify :in-history)))
  (is (string= "\"user_data\"" (json-stringify :user_data)))
  ;; :FALSE was the false marker before the model took jzon's, and it is an
  ;; ordinary keyword now: it denotes the string its name spells, like any other.
  (is (string= "\"false\"" (json-stringify :false)))
  (is (string= "0" (json-stringify 0)))
  (is (string= "-12" (json-stringify -12)))
  (is (string= "9007199254740993" (json-stringify 9007199254740993)))
  ;; A float prints with no exponent marker, which means binding the float
  ;; format to the value's own; the digits are the shortest round-trip ones.
  (is (string= "1.0" (json-stringify 1.0d0)))
  (is (string= "1.0" (json-stringify 1.0)))
  (is (string= "0.1" (json-stringify 0.1d0)))
  (is (string= "0.1" (json-stringify 0.1))))

(test write-containers
  (is (string= "[]" (json-stringify #())))
  (is (string= "[1,2]" (json-stringify #(1 2))))
  (is (string= "{\"a\":1,\"b\":2}" (json-stringify '("a" 1 "b" 2))))
  (is (string= "{\"a\":{\"b\":[1,false,null]}}"
               (json-stringify '("a" ("b" #(1 nil null))))))
  (is (string= "{\"a\":{}}" (json-stringify (list "a" +empty-object+))))
  ;; A symbol key is spelled by its downcased name, which is what lets a keyword
  ;; stand where the original uses a string.
  (is (string= "{\"stream_options\":{\"include_usage\":true}}"
               (json-stringify (list :stream_options (list :include_usage t))))))

(test write-string-escaping
  (is (string= "\"a\\\"b\"" (json-stringify "a\"b")))
  (is (string= "\"a\\\\b\"" (json-stringify "a\\b")))
  (is (string= "\"\\b\\f\\n\\r\\t\""
               (json-stringify (coerce (list #\Backspace #\Page #\Newline #\Return #\Tab) 'string))))
  (is (string= "\"\\u0001\"" (json-stringify (string (code-char 1)))))
  ;; Non-ASCII is written as itself, as `JSON.stringify` writes it.
  (is (string= "\"中文😀\"" (json-stringify "中文😀"))))

(test write-refusals
  (signals json-error (json-stringify 1/2))
  (signals json-error (json-stringify #c(1 2)))
  (signals json-error (json-stringify 'plain-symbol))
  (signals json-error (json-stringify (make-array 2 :element-type '(unsigned-byte 8))))
  (signals json-error (json-stringify (list (list 1 2) 3)))
  (signals json-error (json-stringify (list 1 "a")))
  ;; A NaN is refused by the same predicate, which this SBCL cannot be asked to
  ;; build without untrapping the invalid-operation exception; EIKONAL.HARNESS.UTIL.VALUES'
  ;; own suite leaves it out for the same reason.
  (signals json-error (json-stringify sb-ext:double-float-positive-infinity))
  (signals json-error (json-stringify sb-ext:double-float-negative-infinity)))

(test write-depth-matches-the-readers
  ;; The writer is this file's own recursion, so it enforces the reader's own
  ;; bound rather than one of its own: the deepest document the reader accepts is
  ;; the deepest value the writer spells, and one container past that is refused
  ;; rather than written as a document this port could not read back.
  ;; +MAX-DEPTH+ is not exported, and the double colon is the point — the case
  ;; pins the two to the same number.
  (labels ((nested (containers)
             "A value nested CONTAINERS containers deep."
             (let ((value 1))
               (dotimes (index containers value)
                 (setf value (vector value))))))
    (let ((deepest (nested eikonal.harness.util.json::+max-depth+)))
      (is (same deepest (json-parse (json-stringify deepest)))))
    (signals json-error
      (json-stringify (nested (1+ eikonal.harness.util.json::+max-depth+))))))

;;; ---------------------------------------------------------------------------
;;; The round trip
;;; ---------------------------------------------------------------------------

(test round-trip
  (dolist (document '("null" "true" "false" "0" "-1" "1.5" "\"a\"" "[]" "{}"
                      "[1,2,3]" "{\"a\":1}" "{\"a\":[true,false,null]}"
                      "{\"a\":{}}" "{\"a\":{\"b\":{\"c\":\"d\"}}}"
                      "\"\\u0001\\n\"" "\"中文😀\""))
    (is (string= document (json-stringify (json-parse document)))
        "~a round-trips" document)
    (is (string= document
                 (json-stringify (json-parse (json-stringify (json-parse document)))))
        "~a is a fixed point" document))
  ;; A literal with an exponent reads as a double float, whose spelling is the
  ;; shortest one that reads back to it; both denote the same number.
  (is (string= "100000.0" (json-stringify (json-parse "1e5"))))
  ;; The writer emits no whitespace, so a document with any is normalized rather
  ;; than reproduced; both denote the same value.
  (is (string= "{\"a\":1}" (json-stringify (json-parse "{ \"a\" : 1 }")))))

(test parsed-values-are-json-values
  ;; The two packages have to agree: everything read here must survive the
  ;; values model, and everything that model admits must be writable.
  (dolist (document '("null" "true" "false" "0" "-1" "1.5" "\"a\"" "[]" "{}"
                      "[1,2,3]" "{\"a\":[true,false,null],\"b\":\"c\"}"))
    (is (eikonal.harness.util.values:is-json-value (json-parse document))
        "~a reads as a JSON value" document))
  (dolist (value (list nil t 'null +empty-object+ :text 0 -1 1.5d0 "a" #() '() #(1 2)
                       '("a" 1) '("a" #(nil 'null))))
    (is (eikonal.harness.util.values:is-json-value value))
    (is (eikonal.harness.util.values:is-json-value (json-parse (json-stringify value))))))

;;; ---------------------------------------------------------------------------
;;; Reading a wire object
;;; ---------------------------------------------------------------------------

(test json-object-p-recognizes-plists
  ;; NIL is false rather than the empty object, which is why the empty object has
  ;; a value of its own; a hand-written plist is an object.
  (is (not (json-object-p nil)))
  (is (json-object-p +empty-object+))
  (is (json-object-p '("a" 1)))
  (is (json-object-p '(:a 1)))
  (is (not (json-object-p #(1 2))))
  (is (not (json-object-p "a")))
  (is (not (json-object-p (list 1 2)))))

(test json-object-field-reads-a-string-key
  (let ((object (list "model" "deepseek-flash" "stream" t)))
    (is (equal "deepseek-flash" (json-object-field object "model")))
    (is (eq t (json-object-field object "stream")))))

(test json-object-field-reports-absence
  (multiple-value-bind (value present) (json-object-field (list "a" 1) "b")
    (is (null value))
    (is (not present)))
  ;; An entry holding false is present, and it answers NIL — the same answer an
  ;; absent entry gives — which is the whole reason for the second value.  An
  ;; entry holding null answers the symbol NULL, so it needs no second value to
  ;; be told from an absent one, but the reader reports its presence anyway.
  (multiple-value-bind (value present) (json-object-field (list "a" nil) "a")
    (is (null value))
    (is (not (null present))))
  (multiple-value-bind (value present) (json-object-field (list "a" 'null) "a")
    (is (eq 'null value))
    (is (not (null present)))))

(test json-object-field-does-not-match-a-value
  ;; The walk steps by CDDR, so an entry's value is never mistaken for a key.
  (is (not (nth-value 1 (json-object-field (list "a" "b") "b"))))
  (is (not (nth-value 1 (json-object-field (list "a" 1 "b" 2) 1)))))

(test json-null-p-distinguishes-null-from-false
  (is (json-null-p 'null))
  (is (not (json-null-p nil)))
  (is (not (json-null-p +empty-object+))))

(test json-field-present-p-reads-the-second-value
  (is (json-field-present-p (list "a" nil) "a"))
  (is (not (json-field-present-p (list "a" 1) "b"))))

(test json-object-field-compares-with-equal
  ;; A string key and a keyword of the same name are different entries.
  (is (equal 1 (json-object-field (list "a" 1) "a")))
  (is (not (nth-value 1 (json-object-field (list "a" 1) :a))))
  (is (equal 1 (json-object-field (list :a 1) :a))))
