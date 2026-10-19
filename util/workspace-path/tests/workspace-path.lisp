;;;; workspace-path.lisp --- classification, joining, and display

(in-package #:eikonal.harness.util.workspace-path/tests)

(in-suite workspace-path-suite)

(test addresses-every-path-by-session-and-keeps-absolute-paths-outside-the-workspace
  (is (string= "dsh-resource://file/session/s/src/a.ts"
               (file-address-for "s" "/w" "src/a.ts")))
  (is (string= "dsh-resource://file/session/s/src/a.ts"
               (file-address-for "s" nil "src/a.ts")))
  ;; the root's trailing separator and the path's join into one
  (is (string= "dsh-resource://file/session/s/src/a.ts"
               (file-address-for "s" "/w/" "/w/src/a.ts")))
  (is (string= "dsh-resource://file/session/s/"
               (file-address-for "s" "/w" "/w")))
  ;; a name prefix is not a root, so `/work/a.ts` keeps its absolute path
  (is (string= "dsh-resource://file/session/s//work/a.ts"
               (file-address-for "s" "/w" "/work/a.ts")))
  (is (string= "dsh-resource://file/session/s//etc/hosts"
               (file-address-for "s" nil "/etc/hosts")))
  (is (string= "dsh-resource://file/session/s/x.ts"
               (file-address-for "s" "C:\\w" "C:\\w\\x.ts")))
  (is (string= "dsh-resource://file/session/s/D:/x.ts"
               (file-address-for "s" "C:\\w" "D:\\x.ts")))
  (is (string= "dsh-resource://file/session/s///server/share/x.ts"
               (file-address-for "s" nil "\\\\server\\share\\x.ts")))
  (is (string= "dsh-resource://file/session/s/x.ts"
               (file-address-for "s" "\\\\server\\share" "\\\\server\\share\\x.ts"))))

(test round-trips-a-parent-relative-address-with-either-workspace-root
  (dolist (cwd '("/workspace" nil))
    (let ((address (file-address-for "s" cwd "../outside/a.txt")))
      (is (string= "dsh-resource://file/session/s/../outside/a.txt" address))
      (is (equal (list :scope :session :session-id "s" :path "../outside/a.txt")
                 (parse-file-address address))))))

(test classifies-posix-windows-drive-and-unc-paths-as-absolute
  (dolist (path '("/a/b" "C:\\x\\a.ts" "C:/x/a.ts" "\\\\server\\share"))
    (is (absolute-workspace-path-p path) "~s" path))
  (dolist (path '("src/a.ts" ""))
    (is (not (absolute-workspace-path-p path)) "~s" path)))

(test resolves-relative-paths-without-changing-absolute-paths
  (is (string= "/w/src/a.ts" (resolve-workspace-path "/w" "src/a.ts")))
  (is (string= "/abs/a.ts" (resolve-workspace-path "/w/" "/abs/a.ts")))
  (is (string= "src/a.ts" (resolve-workspace-path nil "src/a.ts")))
  (is (string= "src/a.ts" (resolve-workspace-path "" "src/a.ts")))
  (is (string= "C:\\x\\a.ts" (resolve-workspace-path "/w" "C:\\x\\a.ts")))
  (is (string= "\\\\server\\share" (resolve-workspace-path "/w" "\\\\server\\share"))))

(test keeps-windows-drive-root-and-directory-joins-fully-qualified
  ;; the separator follows the root's own spelling, so a drive root does not
  ;; lose its qualification to a trim
  (is (string= "C:\\src\\a.ts" (resolve-workspace-path "C:\\" "src\\a.ts")))
  (is (string= "C:\\work\\src\\a.ts" (resolve-workspace-path "C:\\work\\" "src\\a.ts")))
  (is (string= "C:/work/src/a.ts" (resolve-workspace-path "C:/work/" "src/a.ts"))))

(test abbreviates-only-descendants-of-a-posix-home
  (is (string= "~" (abbreviate-home-path "/Users/u" "/Users/u")))
  (is (string= "~" (abbreviate-home-path "/Users/u/" "/Users/u")))
  (is (string= "~/Documents/project"
               (abbreviate-home-path "/Users/u/Documents/project" "/Users/u")))
  ;; a sibling whose name merely starts with the home's is not a descendant
  (is (string= "/Users/u2/a.ts" (abbreviate-home-path "/Users/u2/a.ts" "/Users/u")))
  (is (string= "/Users/u/a.ts" (abbreviate-home-path "/Users/u/a.ts")))
  (is (string= "/Users/u/a.ts" (abbreviate-home-path "/Users/u/a.ts" "")))
  ;; a root home has nothing to abbreviate to
  (is (string= "/etc/hosts" (abbreviate-home-path "/etc/hosts" "/")))
  (is (string= "C:\\Users\\u\\project"
               (abbreviate-home-path "C:\\Users\\u\\project" "C:\\Users\\u")))
  (is (string= "\\\\server\\share\\u"
               (abbreviate-home-path "\\\\server\\share\\u" "\\\\server\\share\\u"))))

(test reads-the-final-path-segment-on-both-path-styles
  (is (string= "project" (workspace-title-of "/work/project/")))
  (is (string= "project" (workspace-title-of "C:\\work\\project\\")))
  (is (string= "" (workspace-title-of "/"))))

(test splits-a-path-for-display-after-the-last-separator-of-either-kind
  ;; the separator stays with the directories
  (is (equal '("/work/project/" "notes.md")
             (multiple-value-list (path-parts-of "/work/project/notes.md"))))
  (is (equal '("C:\\work\\project\\" "notes.md")
             (multiple-value-list (path-parts-of "C:\\work\\project\\notes.md"))))
  (is (equal '("\\\\host\\share/" "notes.md")
             (multiple-value-list (path-parts-of "\\\\host\\share/notes.md"))))
  ;; a directory path names its own last segment once the separator goes
  (is (equal '("/work/" "project")
             (multiple-value-list (path-parts-of "/work/project/")))))

(test makes-a-separator-less-or-separator-only-path-all-name
  (is (equal '("" "notes.md")
             (multiple-value-list (path-parts-of "notes.md"))))
  ;; the separator-only path keeps its original spelling, not the trimmed one
  (is (equal '("" "/") (multiple-value-list (path-parts-of "/")))))

(test displays-a-path-relative-to-a-workspace-root-only-within-that-workspace
  (dolist (row '(("/work/report.txt" "/work" "report.txt")
                 ("/work/reports/result.pdf" "/work/" "reports/result.pdf")
                 ("/work-other/report.txt" "/work" "/work-other/report.txt")
                 ("/other/report.txt" "/work" "/other/report.txt")
                 ("report.txt" "/work" "report.txt")
                 ("/work/report.txt" nil "/work/report.txt")
                 ("/work/report.txt" "" "/work/report.txt")
                 ("/report.txt" "/" "report.txt")
                 ("C:\\work\\reports\\result.pdf" "C:\\work" "reports\\result.pdf")
                 ("\\\\server\\share\\report.txt" "\\\\server\\share" "report.txt")))
    (destructuring-bind (path cwd label) row
      (is (string= label (relativize-to-cwd path cwd)) "~s relative to ~s" path cwd))))
