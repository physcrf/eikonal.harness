;;;; home-paths.lisp --- the harness home and the paths derived from it

(in-package #:eikonal.harness.util.home-paths/tests)

(in-suite home-paths-suite)

(test home-directory-is-absolute-and-unseparated
  "The OS home is a non-empty absolute string with no trailing separator."
  (let ((home (home-directory)))
    (is (plusp (length home)))
    (is (char= (char home 0) #\/))
    (is (not (char= (char home (1- (length home))) #\/)))))

(test the-default-home-sits-under-the-os-home
  "With $DSH_HOME unset, the home is `~/.dsh`."
  (with-dsh-home (nil)
    (is (string= (default-dsh-home) (resolve-dsh-home)))
    (is (string= (format nil "~a/~a" (home-directory) +dsh-home-dir-name+)
                 (resolve-dsh-home)))))

(test dsh-home-overrides-the-default
  "$DSH_HOME selects the home when it is not blank."
  (with-dsh-home ("/tmp/dsh-home-paths-explicit")
    (is (string= "/tmp/dsh-home-paths-explicit" (resolve-dsh-home))))
  (with-dsh-home ("/tmp/dsh-home-paths-explicit/")
    (is (string= "/tmp/dsh-home-paths-explicit" (resolve-dsh-home)))))

(test a-blank-dsh-home-counts-as-unset
  "An empty or whitespace-only override never resolves the home to the cwd."
  (dolist (blank (list "" "   " (format nil " ~c " #\Tab)))
    (with-dsh-home (blank)
      (is (string= (default-dsh-home) (resolve-dsh-home))))))

(test an-explicit-path-outranks-the-environment
  "The configured argument wins over $DSH_HOME."
  (with-dsh-home ("/tmp/dsh-home-paths-env")
    (is (string= "/tmp/dsh-home-paths-configured"
                 (resolve-dsh-home "/tmp/dsh-home-paths-configured")))))

(test tilde-prefixes-expand-against-the-os-home
  "A bare `~` and the two `~/` spellings expand; anything else is left alone."
  (let ((home (home-directory)))
    (is (string= home (expand-home-path "~")))
    (is (string= (format nil "~a/sub" home) (expand-home-path "~/sub")))
    (is (string= (format nil "~a/sub" home) (expand-home-path "~\\sub")))
    (is (string= "~other/sub" (expand-home-path "~other/sub")))
    (is (string= "plain/relative" (expand-home-path "plain/relative")))))

(test a-relative-home-resolves-against-the-working-directory
  "`path.resolve` makes a relative value absolute."
  (with-dsh-home ("dsh-home-paths-relative")
    (is (string= (format nil "~a/dsh-home-paths-relative"
                         (string-right-trim "/" (namestring (uiop:getcwd))))
                 (resolve-dsh-home))))
  (with-dsh-home ("/tmp/dsh-home-paths-a/../dsh-home-paths-b")
    (is (string= "/tmp/dsh-home-paths-b" (resolve-dsh-home)))))

(test normalization-drops-redundant-components
  "Duplicate separators, `.` and `..` are resolved away."
  (with-dsh-home ("/tmp//dsh-home-paths-c/./d/../e")
    (is (string= "/tmp/dsh-home-paths-c/e" (resolve-dsh-home))))
  (with-dsh-home ("/..")
    (is (string= "/" (resolve-dsh-home)))))

(test dsh-home-path-joins-segments-onto-the-home
  "Segments are appended, and an empty one contributes nothing."
  (with-dsh-home ("/tmp/dsh-home-paths-join")
    (is (string= "/tmp/dsh-home-paths-join" (eikonal.harness.home-path)))
    (is (string= "/tmp/dsh-home-paths-join/sessions" (eikonal.harness.home-path "sessions")))
    (is (string= "/tmp/dsh-home-paths-join/a/b" (eikonal.harness.home-path "a" "b")))
    (is (string= "/tmp/dsh-home-paths-join/a/b" (eikonal.harness.home-path "a/" "/b")))
    (is (string= "/tmp/dsh-home-paths-join/a" (eikonal.harness.home-path "a" "")))))

(test dsh-cache-path-accepts-a-segment-or-an-override
  "The string form appends after `cache`; the plist form replaces the home."
  (with-dsh-home ("/tmp/dsh-home-paths-cache")
    (is (string= "/tmp/dsh-home-paths-cache/cache" (eikonal.harness.cache-path)))
    (is (string= "/tmp/dsh-home-paths-cache/cache/x" (eikonal.harness.cache-path "x")))
    (is (string= "/tmp/dsh-home-paths-cache/cache/x/y" (eikonal.harness.cache-path "x" "y")))
    (is (string= "/tmp/dsh-home-paths-other/cache/x"
                 (eikonal.harness.cache-path (list :dsh-home "/tmp/dsh-home-paths-other") "x")))))

(test dsh-home-display-names-the-home-symbolically
  "The default home prints as `~/.dsh` and every other home as `$DSH_HOME`."
  (with-dsh-home (nil)
    (is (string= +default-dsh-home-display+ (eikonal.harness.home-display (resolve-dsh-home)))))
  (with-dsh-home ("/tmp/dsh-home-paths-display")
    (is (string= (format nil "$~a" +eikonal.harness.home-env+)
                 (eikonal.harness.home-display (resolve-dsh-home)))))
  ;; The default spelling is recognised even while $DSH_HOME points at it.
  (with-dsh-home ((default-dsh-home))
    (is (string= +default-dsh-home-display+ (eikonal.harness.home-display (resolve-dsh-home))))))


(defun eikonal.harness.util.workspace-path/tests::run-tests ()
  "Run the workspace-path and home-paths suites."
  (let ((workspace (run 'eikonal.harness.util.workspace-path/tests::workspace-path-suite))
        (home (run 'eikonal.harness.util.workspace-path/tests::home-paths-suite)))
    (explain! workspace)
    (explain! home)
    (unless (and (results-status workspace) (results-status home))
      (error "path util tests failed."))))
