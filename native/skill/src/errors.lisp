;;;; errors.lisp --- the refusals the skill registry authors itself
;;;;
;;;; The refusal family is not re-authored.  The legacy package's conditions are
;;;; imported by PACKAGE.LISP and re-exported, because both registries and every
;;;; provider in the transition signal and catch the same classes: a native
;;;; provider's malformed candidate and a legacy provider's malformed candidate
;;;; must reach one handler, and two packages spelling the same condition would be
;;;; two classes.
;;;;
;;;; The report strings, the codes, and the slots are unchanged from the source
;;;; file.  The one transition property this file records is that the condition
;;;; identity is shared; there is no native definition to keep beside it.
