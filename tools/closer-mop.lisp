;;;; closer-mop.lisp --- minimal CLOSER-MOP package aliases on Miser.

#+miser
(defpackage #:closer-mop
  (:use)
  (:import-from #:miser-mop
                #:class-slots
                #:slot-definition-name)
  (:export #:class-slots
           #:slot-definition-name))
