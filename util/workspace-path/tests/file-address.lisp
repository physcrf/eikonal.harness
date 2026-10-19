;;;; file-address.lisp --- the address grammar

(in-package #:eikonal.harness.util.workspace-path/tests)

(in-suite workspace-path-suite)

(test round-trips-a-session-relative-path-with-encoded-segments
  (let ((address (session-file-address "s 1" "w/a b#c?.txt")))
    (is (string= "dsh-resource://file/session/s%201/w/a%20b%23c%3F.txt" address))
    (is (equal (list :scope :session :session-id "s 1" :path "w/a b#c?.txt")
               (parse-file-address address)))))

(test drops-a-leading-dot-slash-and-names-the-root-with-an-empty-path
  (is (string= "dsh-resource://file/session/s/src/a.ts"
               (session-file-address "s" "./src/a.ts")))
  ;; every leading `./` goes, not just the first
  (is (string= "dsh-resource://file/session/s/../outside/a.txt"
               (session-file-address "s" "././../outside/a.txt")))
  (is (string= "dsh-resource://file/session/s/src/a.ts"
               (session-file-address "s" "src\\a.ts")))
  (is (string= "dsh-resource://file/session/s/"
               (session-file-address "s" "")))
  ;; an empty path is the workspace root, which is a path and not a missing one
  (is (equal (list :scope :session :session-id "s" :path "")
             (parse-file-address "dsh-resource://file/session/s/"))))

(test round-trips-an-absolute-path-in-a-session-address
  ;; the leading `/` is kept, so the address has an empty segment after the id,
  ;; which is what tells the Host the path is not workspace-relative
  (dolist (row '(("/etc/hosts" "/etc/hosts" "dsh-resource://file/session/s//etc/hosts")
                 ("/" "/" "dsh-resource://file/session/s//")
                 ("C:\\w\\x.ts" "C:/w/x.ts" "dsh-resource://file/session/s/C:/w/x.ts")
                 ("\\\\server\\share\\x.ts" "//server/share/x.ts"
                  "dsh-resource://file/session/s///server/share/x.ts")
                 ("/a b#c?%.txt" "/a b#c?%.txt"
                  "dsh-resource://file/session/s//a%20b%23c%3F%25.txt")))
    (destructuring-bind (input path expected) row
      (let ((address (session-file-address "s" input)))
        (is (string= expected address) "~s" input)
        (is (equal (list :scope :session :session-id "s" :path path)
                   (parse-file-address address))
            "~s" input)))))

(test gives-the-same-absolute-path-different-addresses-in-different-sessions
  (is (string= "dsh-resource://file/session/s1//etc/hosts"
               (session-file-address "s1" "/etc/hosts")))
  (is (string= "dsh-resource://file/session/s2//etc/hosts"
               (session-file-address "s2" "/etc/hosts"))))

(test keeps-the-session-id-and-the-unresolved-path
  ;; the codec encodes and decodes; it never resolves `.` or `..`
  (dolist (path '("../outside/a.txt"
                  "dir/../outside/a.txt"
                  "dir/./a.txt"
                  "/workspace/../outside/a.txt"
                  "C:/workspace/../outside/a.txt"
                  "//server/share/workspace/../outside/a.txt"))
    (is (equal (list :scope :session :session-id "s 1" :path path)
               (parse-file-address (session-file-address "s 1" path)))
        "~s" path)))

(test keeps-the-unresolved-absolute-path-without-a-session
  (dolist (path '("/workspace/../outside/a.txt"
                  "C:/workspace/../outside/a.txt"
                  "//server/share/workspace/../outside/a.txt"))
    (is (equal (list :scope :absolute :path path)
               (parse-file-address (absolute-file-address path)))
        "~s" path)))

(test decodes-an-encoded-segment-once-without-resolving-dot-segments
  (dolist (row '(("./a.txt" "./a.txt")
                 ("%2e%2E/outside/a.txt" "../outside/a.txt")
                 ("dir/%2E/a.txt" "dir/./a.txt")
                 ("%252e%252e/a.txt" "%2e%2e/a.txt")
                 ("a%2Fb%5Cc.txt" "a/b\\c.txt")))
    (destructuring-bind (encoded path) row
      ;; the id is encoded too, so `s%2F1` is the single id `s/1`
      (is (equal (list :scope :session :session-id "s/1" :path path)
                 (parse-file-address
                  (concatenate 'string "dsh-resource://file/session/s%2F1/" encoded)))
          "~s" encoded))))

(test ignores-a-literal-suffix-without-consuming-encoded-filename-characters
  (dolist (suffix '("?download=1#section" "#section?download=1"
                    "?ignored=%E0%A4%A" "#ignored=%ZZ"))
    ;; a malformed escape inside the suffix is dropped with the suffix, and the
    ;; encoded `?`, `#` and `%` in the filename survive
    (is (equal (list :scope :session :session-id "s" :path "dir/../a?b#c%.txt")
               (parse-file-address
                (concatenate 'string
                             "dsh-resource://file/session/s/dir/../a%3Fb%23c%25.txt"
                             suffix)))
        "~s" suffix)
    (is (equal (list :scope :absolute :path "/workspace/../a?b#c%.txt")
               (parse-file-address
                (concatenate 'string
                             "dsh-resource://file/absolute/workspace/../a%3Fb%23c%25.txt"
                             suffix)))
        "~s" suffix)))

(test round-trips-an-absolute-posix-path-with-the-leading-slash-dropped
  (let ((address (absolute-file-address "/home/me/notes.md")))
    (is (string= "dsh-resource://file/absolute/home/me/notes.md" address))
    (is (equal (list :scope :absolute :path "/home/me/notes.md")
               (parse-file-address address)))))

(test round-trips-an-absolute-windows-drive-path
  ;; backslashes normalize and the colon stays literal, so the drive reads as it
  ;; was written
  (let ((address (absolute-file-address "C:\\w\\x.ts")))
    (is (string= "dsh-resource://file/absolute/C:/w/x.ts" address))
    (is (equal (list :scope :absolute :path "C:/w/x.ts")
               (parse-file-address address)))))

(test keeps-a-unc-path-s-identity-in-an-absolute-address
  ;; one empty first segment survives the round trip, which is what tells a UNC
  ;; path apart from a POSIX one
  (let ((address (absolute-file-address "\\\\server\\share\\x.ts")))
    (is (string= "dsh-resource://file/absolute//server/share/x.ts" address))
    (is (equal (list :scope :absolute :path "//server/share/x.ts")
               (parse-file-address address)))))

(test decodes-either-spelling-of-a-path-segment
  ;; a `+` is literal, as it is in a URI path; only `%XX` is an escape
  (is (string= "w/a+b.txt"
               (getf (parse-file-address "dsh-resource://file/session/s/w/a+b.txt")
                     :path)))
  (is (string= "w/a+b.txt"
               (getf (parse-file-address "dsh-resource://file/session/s/w/a%2Bb.txt")
                     :path)))
  (is (string= "/w/a+b.txt"
               (getf (parse-file-address "dsh-resource://file/absolute/w/a%2Bb.txt")
                     :path))))

(test rejects-anything-that-is-not-a-file-address-in-a-known-scope
  (dolist (address '("dsh-resource://terminal/session/s/1"
                     "dsh-resource://File/session/s/w/x.ts"
                     "DSH-RESOURCE://file/session/s/w/x.ts"
                     "dsh-resource://file/shared/s/w/x"
                     "file://sessions/s/w/x.ts"
                     "file:///w/x.ts"
                     "dsh-resource://file/session/s"
                     "dsh-resource://file/session"
                     "dsh-resource://file/session//a.txt"
                     "dsh-resource://file/absolute"
                     "dsh-resource://file/absolute/"
                     "dsh-resource://file/absolute//"
                     "dsh-resource://file"
                     "sidebar://files"
                     "notes.txt"
                     "dsh-resource://file/session/s/%E0%A4%A"
                     "dsh-resource://file/session/%/a.txt"
                     "dsh-resource://file/absolute/a%ZZ.txt"))
    (is (null (parse-file-address address)) "~s" address)))
