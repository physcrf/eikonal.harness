;;;; package.lisp --- package definition

(defpackage #:dsh.util.code-language
  (:use #:cl)
  (:export
   #:language-for-path
   #:read-lang-hint-for-path
   #:+code-highlight-extensions+
   #:+language-extensions+
   #:+extension->language+
   #:+short-by-language+
   #:+read-lang-by-extension+))
