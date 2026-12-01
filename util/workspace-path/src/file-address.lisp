;;;; file-address.lisp --- the dsh-resource://file/… address grammar
;;;;
;;;; Port of packages/util/workspace-path/src/file-address.ts.
;;;;
;;;; Every resource address is `dsh-resource://<type>/…`, the URI host naming the
;;;; resource protocol.  For `file` the path opens with the scope:
;;;;
;;;;   dsh-resource://file/session/<sessionId>/<path>   names a file relative to
;;;;     that session's workspace root, or by an absolute path; the host resolves
;;;;     it against the root it holds for the session.
;;;;   dsh-resource://file/absolute/<path>              names a file by its
;;;;     absolute path with the leading `/` dropped.  A Windows drive keeps its
;;;;     colon, and a UNC path keeps one empty first segment.
;;;;
;;;; Every id and path segment is component-encoded, so a name carrying `#`, `?`
;;;; or a space survives the round trip; `:` stays literal so a drive letter
;;;; reads as it was written.  Nothing here touches a filesystem: a path is a
;;;; string, and `.` and `..` are carried through unresolved.
;;;;
;;;; The codec is hand-written because the round trip is the contract.  The
;;;; original leans on `encodeURIComponent` and `decodeURIComponent`, whose
;;;; unreserved set and whose refusal of a malformed escape are what the tests
;;;; pin; CL has neither, and the two octet conversions below are SBCL's.

(in-package #:eikonal.harness.util.workspace-path)

(alexandria:define-constant +file-address-prefix+ "dsh-resource://file/"
  :test #'equalp
  :documentation "The scheme and type every file address opens with.")

(alexandria:define-constant +unreserved-characters+ "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()"
  :test #'equalp
  :documentation "The characters `encodeURIComponent` leaves alone, `:` excepted.

The colon is in this set rather than encoded and then replaced, which is what
the original does: `%3A` can only ever come from a colon here, because a literal
percent sign is itself encoded.")

;;; ---------------------------------------------------------------------------
;;; The codec
;;; ---------------------------------------------------------------------------

(defun %encode-segment (segment)
  "SEGMENT percent-encoded, with `:` left literal."
  (with-output-to-string (out)
    (loop for character across segment
          do (if (or (find character +unreserved-characters+)
                     (char= character #\:))
                 (write-char character out)
                 (loop for byte across (sb-ext:string-to-octets
                                        (string character) :external-format :utf-8)
                       do (format out "%~2,'0X" byte))))))

(defun %encode-path (path)
  "PATH, a `/`-separated path, encoded segment by segment."
  (format nil "~{~a~^/~}" (mapcar #'%encode-segment (uiop:split-string path :separator "/"))))

(defun %decode-segment (segment)
  "SEGMENT decoded once, or an error when it is not validly encoded.

A malformed escape and an octet sequence that is not UTF-8 both signal, which is
what `decodeURIComponent` does with its URIError.  A `+` is literal, as it is
there: only `%XX` is an escape."
  (let ((bytes (make-array 0 :element-type '(unsigned-byte 8)
                             :adjustable t :fill-pointer 0))
        (index 0)
        (length (length segment)))
    (loop while (< index length)
          do (let ((character (char segment index)))
               (if (char= character #\%)
                   (progn
                     (when (> (+ index 2) (1- length))
                       (error 'malformed-escape-error :index index :segment segment))
                     (let ((high (digit-char-p (char segment (1+ index)) 16))
                           (low (digit-char-p (char segment (+ index 2)) 16)))
                       (unless (and high low)
                         (error 'malformed-escape-error :index index :segment segment))
                       (vector-push-extend (+ (* high 16) low) bytes))
                     (incf index 3))
                   (progn
                     (loop for byte across (sb-ext:string-to-octets
                                            (string character) :external-format :utf-8)
                           do (vector-push-extend byte bytes))
                     (incf index)))))
    (sb-ext:octets-to-string (coerce bytes '(simple-array (unsigned-byte 8) (*)))
                             :external-format :utf-8)))

(defun %drive-segment-p (segment)
  "Whether SEGMENT is a Windows drive, as in `C:`."
  (and segment
       (= 2 (length segment))
       (alpha-char-p (char segment 0))
       (char= (char segment 1) #\:)))

;;; ---------------------------------------------------------------------------
;;; Building an address
;;; ---------------------------------------------------------------------------

(defun %strip-dot-slashes (path)
  "PATH with every leading `./` removed."
  (loop while (uiop:string-prefix-p "./" path)
        do (setf path (subseq path 2)))
  path)

(defun session-file-address (session-id path)
  "The address of a file read through SESSION-ID.

PATH is absolute or workspace-relative in either separator spelling; its
backslashes are normalized to `/` and its leading `./` prefixes are dropped.  An
empty PATH names the workspace root itself."
  (let ((normalized (%strip-dot-slashes (substitute #\/ #\\ path))))
    (concatenate 'string +file-address-prefix+ "session/"
                 (%encode-segment session-id) "/"
                 (%encode-path normalized))))

(defun absolute-file-address (path)
  "The address of a file named by its absolute PATH, which carries no session.

Backslashes are normalized to `/` and the leading `/` is dropped, except that a
UNC path (`\\\\server\\share`) keeps one empty first segment, which is what tells
it apart from a POSIX path."
  (let* ((normalized (substitute #\/ #\\ path))
         (unc (uiop:string-prefix-p "//" normalized))
         (absolute (string-left-trim "/" normalized)))
    (concatenate 'string +file-address-prefix+ "absolute/"
                 (if unc "/" "")
                 (%encode-path absolute))))

;;; ---------------------------------------------------------------------------
;;; Reading an address back
;;; ---------------------------------------------------------------------------

(defun parse-file-address (address)
  "Read ADDRESS into its parts, or return NIL when it is not a file address.

The parts are a plist with `:scope` naming the scope: `:session` also carries
`:session-id`, and `:absolute` carries neither.  Both carry `:path`, `/`-separated
and decoded, and neither has `.` or `..` resolved.

A query or fragment suffix is ignored rather than read, so a `?` or `#` in a
filename survives as its own escape.  A string that is not a
`dsh-resource://file/` URI in a known scope with a path, or whose id or a segment
is not validly encoded, is not an address."
  (handler-case
      (let ((prefix +file-address-prefix+))
        (unless (uiop:string-prefix-p prefix address)
          (return-from parse-file-address nil))
        (let* ((end (position-if (lambda (character)
                                   (or (char= character #\?)
                                       (char= character #\#)))
                                 address))
               (body (subseq address (length prefix) end))
               (parts (uiop:split-string body :separator "/"))
               (scope (first parts))
               (rest (rest parts)))
          (cond
            ((string= scope "session")
             (let ((id (first rest))
                   (segments (rest rest)))
               ;; An id and at least one segment are both required, so a bare
               ;; `session/s` names nothing and `session//a.txt` has no id.
               (when (or (null id) (string= id "") (null segments))
                 (return-from parse-file-address nil))
               (list :scope :session
                     :session-id (%decode-segment id)
                     :path (format nil "~{~a~^/~}"
                                   (mapcar #'%decode-segment segments)))))
            ((string= scope "absolute")
             ;; An empty first segment with more behind it is a UNC path's `//`;
             ;; alone it is no path at all.
             (let* ((unc (and rest
                              (string= (first rest) "")
                              (> (length rest) 1)))
                    (segments (mapcar #'%decode-segment
                                      (if unc (rest rest) rest))))
               (when (or (null segments) (string= (first segments) ""))
                 (return-from parse-file-address nil))
               (if unc
                   (list :scope :absolute
                         :path (format nil "//~{~a~^/~}" segments))
                   (list :scope :absolute
                         :path (if (%drive-segment-p (first segments))
                                   (format nil "~{~a~^/~}" segments)
                                   (format nil "/~{~a~^/~}" segments))))))
            (t nil))))
    ;; A malformed escape is a rejected address rather than an error, which is
    ;; how the original's `catch` reads its URIError.
    (error () nil)))
