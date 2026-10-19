;;;; dump-schema.lisp --- printing the profile's configuration schema
;;;;
;;;; Port of `packages/apps/cli/src/dump-config-schema.ts': the boot-free schema dump.
;;;; The document itself is app-boot's `CONFIG-SCHEMA-DOCUMENT'; what belongs to the CLI is
;;;; the decision to build it without mounting the profile, to check it, and to print it as
;;;; one JSON document followed by a newline.
;;;;
;;;; Differences from the original:
;;;;   Printing is a function of the document
;;;;     The original writes to stdout directly.  `RENDER-CONFIG-SCHEMA-DUMP' answers the
;;;;     text, so a test can read it and a caller can choose where it goes.
;;;;   The self-check runs before printing
;;;;     A dump that cannot validate what it prints would mislead a consumer more than an
;;;;     error would, so the document is checked first (app-boot's
;;;;     `CONFIG-SCHEMA-DOCUMENT-PROBLEMS').

(in-package #:eikonal.harness.apps.cli)

(defun render-config-schema-dump (document)
  "DOCUMENT as the text a `--dump-config-schema' run prints.

The document is checked first: a dangling `$ref' or a missing `$defs' entry would ship a
schema no consumer can validate against, and an error is the honest answer."
  (eikonal.harness.boot.app-boot:assert-config-schema-document document)
  (concatenate 'string (eikonal.harness.util.json:json-stringify document) (string #\Newline)))

(defun dump-config-schema-text (document)
  "DOCUMENT printed as the schema dump, or its problem signalled as an error."
  (render-config-schema-dump document))
