;;;; code-language.lisp --- the table, the path projection, and the persisted hint

(in-package #:eikonal.harness.util.code-language/tests)

(in-suite code-language-suite)

;;; ---------------------------------------------------------------------------
;;; language-for-path
;;; ---------------------------------------------------------------------------

(test language-for-path-table
  "The curated extensions resolve to the grammar ids the original declares."
  (dolist (case '(("build.bat" . "bat") ("build.cmd" . "bat")
                  ("deploy.ps1" . "powershell") ("module.psm1" . "powershell")
                  ("data.psd1" . "powershell") ("config.fish" . "fish")
                  ("app.properties" . "ini") ("app.conf" . "ini") ("app.cfg" . "ini")
                  (".env" . "dotenv") ("server.log" . "log")
                  ("change.diff" . "diff") ("fix.patch" . "diff") ("api.http" . "http")
                  ("notebook.ipynb" . "json") ("table.csv" . "csv")
                  ("guide.rst" . "rst") ("paper.tex" . "latex") ("style.sty" . "latex")
                  ("doc.cls" . "latex") ("refs.bib" . "bibtex") ("Info.plist" . "xml")
                  ("logo.svg" . "xml") ("manual.adoc" . "asciidoc")
                  ("analysis.r" . "r") ("model.jl" . "julia") ("main.dart" . "dart")
                  ("Main.scala" . "scala") ("core.clj" . "clojure") ("ui.cljs" . "clojure")
                  ("data.edn" . "clojure") ("app.erl" . "erlang") ("app.hrl" . "erlang")
                  ("app.ex" . "elixir") ("app.exs" . "elixir") ("Main.hs" . "haskell")
                  ("Types.fs" . "fsharp") ("Types.fsi" . "fsharp") ("script.fsx" . "fsharp")
                  ("Form.vb" . "vb") ("script.pl" . "perl") ("Module.pm" . "perl")
                  ("top.v" . "verilog") ("top.sv" . "system-verilog")
                  ("defs.svh" . "system-verilog") ("schema.graphql" . "graphql")
                  ("query.gql" . "graphql") ("message.proto" . "proto")
                  ("main.tf" . "hcl") ("terraform.tfvars" . "hcl") ("stack.hcl" . "hcl")
                  ("build.groovy" . "groovy") ("flake.nix" . "nix")
                  ("App.vue" . "vue") ("App.svelte" . "svelte")
                  ("Makefile" . nil) ("build.mk" . "make")
                  ("CMakeLists.cmake" . "cmake") ("build.gradle" . "groovy")))
    (is (equal (cdr case) (language-for-path (car case)))
        "~s should resolve to ~s" (car case) (cdr case))))

(test language-for-path-agreed-extensions
  "The extensions the preview and read tables already agreed on."
  (is (equal "typescript" (language-for-path "src/a.ts")))
  (is (equal "typescript" (language-for-path "src/a.TSX")))
  (is (equal "javascript" (language-for-path "/abs/module.mjs")))
  (is (equal "yaml" (language-for-path "conf.yml")))
  (is (equal "markdown" (language-for-path "README.md")))
  (is (equal "rust" (language-for-path "C:\\src\\main.rs"))))

(test language-for-path-extra-suffixes
  "Every suffix the preview registry declares beyond the persisted read hints."
  (dolist (extension '("jsonl" "ndjson" "pyw" "pyi" "rake" "gemspec" "hh" "hxx"
                       "kts" "xhtml" "xsd" "xsl" "xslt"))
    (is (language-for-path (format nil "file.~a" extension))
        "~a should be recognized" extension)))

(test language-for-path-case-and-separators
  "Matching ignores case and both path separators."
  (is (equal "powershell" (language-for-path "C:\\path\\X.PS1")))
  (is (equal "bat" (language-for-path "C:\\Proj\\Build.CMD")))
  (is (equal "scala" (language-for-path "dir\\sub\\Main.SCALA"))))

(test language-for-path-suffix-rules
  "The suffix is the text after the last dot of the final path segment."
  (is (null (language-for-path "a.py.bak")))
  (is (null (language-for-path "archive.tar.gz")))
  (is (null (language-for-path "/dir.py/plain")))
  (is (null (language-for-path "dir.ts/README"))))

(test language-for-path-misses
  "Dotfiles, extensionless names, trailing dots, and unknown suffixes answer NIL."
  (is (null (language-for-path ".gitignore")))
  (is (null (language-for-path "/etc/hosts")))
  (is (null (language-for-path "trailingdot.")))
  (is (null (language-for-path "data.unknownext"))))

(test language-for-path-prototype-keys
  "A suffix naming an Object.prototype member misses the table."
  (dolist (path '("foo.constructor" "foo.__proto__" "foo.toString" "foo.hasOwnProperty"))
    (is (null (language-for-path path)) "~a should not resolve" path)))

(test language-for-path-unlisted
  "Certificate, lock, and TSV suffixes stay unlisted."
  (dolist (extension '("pem" "crt" "key" "cer" "lock" "tsv"))
    (is (null (language-for-path (format nil "secret.~a" extension)))
        "~a should stay unlisted" extension)))

;;; ---------------------------------------------------------------------------
;;; read-lang-hint-for-path
;;; ---------------------------------------------------------------------------

(test read-lang-hint-recorded-values
  "The short hints recorded sessions already hold."
  (is (equal "ts" (read-lang-hint-for-path "src/a.ts")))
  (is (equal "tsx" (read-lang-hint-for-path "src/a.tsx")))
  (is (equal "ts" (read-lang-hint-for-path "src/a.mts")))
  (is (equal "ts" (read-lang-hint-for-path "src/a.cts")))
  (is (equal "js" (read-lang-hint-for-path "src/a.js")))
  (is (equal "jsx" (read-lang-hint-for-path "src/a.jsx")))
  (is (equal "js" (read-lang-hint-for-path "src/a.mjs")))
  (is (equal "js" (read-lang-hint-for-path "src/a.cjs")))
  (is (equal "json" (read-lang-hint-for-path "src/a.jsonc")))
  (is (equal "cpp" (read-lang-hint-for-path "src/a.cc")))
  (is (equal "cpp" (read-lang-hint-for-path "src/a.hpp")))
  (is (equal "sh" (read-lang-hint-for-path "src/a.sh")))
  (is (equal "kotlin" (read-lang-hint-for-path "src/a.kt")))
  (is (equal "md" (read-lang-hint-for-path "README.md")))
  (is (equal "md" (read-lang-hint-for-path "README.markdown")))
  (is (equal "html" (read-lang-hint-for-path "page.htm"))))

(test read-lang-hint-short-ids
  "A suffix with no persisted override answers its language's short name."
  (is (equal "ps1" (read-lang-hint-for-path "build.ps1")))
  (is (equal "csv" (read-lang-hint-for-path "table.csv")))
  (is (equal "env" (read-lang-hint-for-path ".env")))
  (is (equal "tf" (read-lang-hint-for-path "infra.tf")))
  (is (equal "tex" (read-lang-hint-for-path "paper.tex")))
  (is (equal "log" (read-lang-hint-for-path "server.log")))
  (is (equal "proto" (read-lang-hint-for-path "message.proto")))
  (is (equal "hcl" (read-lang-hint-for-path "nomad.hcl")))
  (is (equal "tf" (read-lang-hint-for-path "main.tf")))
  (is (equal "tfvars" (read-lang-hint-for-path "terraform.tfvars")))
  (is (equal "gradle" (read-lang-hint-for-path "build.gradle")))
  (is (equal "groovy" (read-lang-hint-for-path "build.groovy"))))

(test read-lang-hint-every-suffix
  "Every suffix persists an allowed short id, not a leaked canonical grammar id."
  (let ((allowed (append (mapcar #'cdr +short-by-language+)
                         '("tsx" "jsx" "tf" "tfvars" "gradle"))))
    (loop for extension across +code-highlight-extensions+
          for hint = (read-lang-hint-for-path (format nil "file.~a" extension))
          do (is (stringp hint) "~a should persist a hint" extension)
             (is (member hint allowed :test #'equal)
                 "~a persisted ~s, which is not an allowed short id" extension hint))))

(test read-lang-hint-misses
  "An unrecognized suffix answers NIL."
  (dolist (path '(".gitignore" "/etc/hosts" "trailingdot." "data.unknownext"
                  "foo.constructor"))
    (is (null (read-lang-hint-for-path path)) "~a should not persist a hint" path)))

;;; ---------------------------------------------------------------------------
;;; +code-highlight-extensions+
;;; ---------------------------------------------------------------------------

(test highlight-extensions-shape
  "Every recognized suffix appears exactly once and the list is substantial."
  (let ((seen (make-hash-table :test #'equal)))
    (loop for extension across +code-highlight-extensions+
          do (is (not (gethash extension seen)) "~a is listed twice" extension)
             (setf (gethash extension seen) t)))
  (is (> (length +code-highlight-extensions+) 100)))

(test highlight-extensions-resolve
  "Every listed suffix resolves back to a language."
  (loop for extension across +code-highlight-extensions+
        do (is (language-for-path (format nil "file.~a" extension))
               "~a should resolve" extension)))
