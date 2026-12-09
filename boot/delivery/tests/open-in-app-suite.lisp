;;;; suite.lisp --- expansion and the registry dump

(in-package #:eikonal.harness.native.open-in-app/tests)

(def-suite open-in-app-suite :description "The open-in-app resolver's pure half.")

(in-suite open-in-app-suite)

(defparameter +env+ '(("ProgramFiles" . "C:/Program Files")
                      ("LOCALAPPDATA" . "C:/Users/u/AppData/Local")))

;;; ---------------------------------------------------------------------------
;;; Candidate expansion
;;;

(test a-candidate-expands-its-variables
  (is (equal "C:/Program Files/App/app.exe"
             (expand-candidate "${ProgramFiles}/App/app.exe" +env+ "/home/u")))
  ;; Several references, and literal text around them.
  (is (equal "C:/Users/u/AppData/Local/App/app.exe"
             (expand-candidate "${LOCALAPPDATA}/App/app.exe" +env+ "/home/u"))))

(test a-candidate-with-a-tilde-prefix-is-joined-with-home
  (is (equal "/home/u/bin/app" (expand-candidate "~/bin/app" +env+ "/home/u")))
  ;; A bare `~' is not a home reference.
  (is (equal "~app" (expand-candidate "~app" +env+ "/home/u"))))

(test an-unset-variable-expands-to-nil
  ;; A launcher whose path holds a literal ${VAR} would be launched at nonsense, so the
  ;; candidate is dropped instead.
  (is (null (expand-candidate "${MISSING}/app.exe" +env+ "/home/u")))
  ;; One unset reference among set ones still drops it.
  (is (null (expand-candidate "${ProgramFiles}/${MISSING}/app.exe" +env+ "/home/u"))))

(test an-unterminated-reference-is-kept-literally
  ;; No closing brace: the text is not a reference, so it stays as it is.
  (is (equal "C:/x/${Broken" (expand-candidate "C:/x/${Broken" +env+ "/home/u"))))

;;; ---------------------------------------------------------------------------
;;; Registry values
;;;

(test a-registry-value-expands-percent-references
  (is (equal "C:/Program Files/App" (expand-registry-value "%ProgramFiles%/App" +env+)))
  (is (null (expand-registry-value "%Nope%/App" +env+))))

;;; ---------------------------------------------------------------------------
;;; The registry dump
;;;

(defparameter +dump+
  (format nil "HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\App Paths\\code.exe~%    (Default)    REG_SZ    \"C:\\Program Files\\Microsoft VS Code\\Code.exe\"~%    Path    REG_SZ    C:\\bin~%HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\App~%    DisplayName    REG_SZ    Some App~%    InstallLocation    REG_EXPAND_SZ    C:\\App~%"))

(test a-dump-is-subkeys-of-values
  (let* ((keys (parse-registry-dump +dump+))
         (app (assoc "HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\App Paths\\code.exe"
                     keys :test #'equal))
         (uninstall (assoc "HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\App"
                           keys :test #'equal)))
    (is (= 2 (length keys)))
    (is (equal "C:\\bin" (cdr (assoc "Path" (second app) :test #'equal))))
    ;; The localized default marker is normalized to `(Default)'.
    (is (equal (format nil "\"C:\\Program Files\\Microsoft VS Code\\Code.exe\"")
               (cdr (assoc "(Default)" (second app) :test #'equal))))
    (is (equal "Some App" (cdr (assoc "DisplayName" (second uninstall) :test #'equal))))
    ;; REG_EXPAND_SZ keeps its data too.
    (is (equal "C:\\App" (cdr (assoc "InstallLocation" (second uninstall) :test #'equal))))))

(test a-dump-without-values-or-with-noise-still-reads
  (is (null (parse-registry-dump "")))
  (let* ((keys (parse-registry-dump (format nil "HKEY_X~%garbage line~%    Key    REG_DWORD    0x1~%")))
         (first-key (first keys)))
    (is (= 1 (length keys)))
    ;; Other value types are skipped rather than misread.
    (is (null (second first-key)))))

(eikonal.harness.util.test-support:define-test-runner run-tests open-in-app-suite "Harness open-in-app resolver Common Lisp port")
