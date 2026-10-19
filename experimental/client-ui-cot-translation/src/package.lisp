;;;; package.lisp --- package definition

(defpackage #:dsh.experimental.client-ui-cot-translation
  (:use #:cl)
  (:export
   #:+provider-preferences+
   #:+language-preference-pattern+
   #:language-preference-p
   #:provider-preference-p
   #:resolve-cot-translation-config
   #:resolve-selected-spec
   #:translation-failure))
