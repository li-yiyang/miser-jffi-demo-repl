;;;; ed.lisp --- Browser adapter over the unmodified Second-Climacs frontend.

(defpackage #:browser-ed
  (:use #:cl)
  (:local-nicknames (#:base #:second-climacs-term-base)
                    (#:tty  #:term))
  (:export #:start)
  (:documentation
   "Browser adapter for the unmodified Second-Climacs terminal frontend.

The demo supplies a synchronous terminal driver backed by an input queue:
xterm.js input is queued while upstream RUN-EDITOR owns the loop.  Upstream
handles event decoding, dispatch, redisplay and its persistent session frame.
The demo only opens the requested target before entering RUN-EDITOR."))

(in-package #:browser-ed)

;; Miser records its own source files relative to the source tree, while the
;; browser publishes that tree under /miser/.
(pushnew (cons (pathname "src/") (pathname "/miser/src/"))
         miser-ext:*source-lookup-translations*
         :test #'equal)

;;;; Browser input queue

(defvar *input-bytes* nil
  "Octets from the current xterm input string not yet read by the editor.")
(defvar *input-offset* 0
  "First unread byte in *INPUT-BYTES*.")
(defvar *resize-pending-p* nil
  "True when xterm reported a resize since the last editor read.")

(defun reset-input ()
  (setq *input-bytes* nil
        *input-offset* 0
        *resize-pending-p* nil))

(defun mark-resize ()
  "Remember that xterm reported a resize for the next editor read."
  (setq *resize-pending-p* t)
  nil)

(defun fill-input ()
  "Fetch the next xterm.js input string into *INPUT-BYTES*."
  (when (null *input-bytes*)
    (let ((data (xterm:editor-input-shift)))
      (when (stringp data)
        (setq *input-bytes* (miser-ext:string-to-octets data)
              *input-offset* 0))))
  (not (null *input-bytes*)))

(defun editor-reader (buffer timeout)
  "Read queued xterm bytes into BUFFER for upstream TERM:READ-EVENT.
TIMEOUT is ignored because input arrives in a JavaScript queue polled while
the upstream loop cooperatively yields to the browser."
  (declare (ignore timeout))
  (cond
    ((and (fill-input) (< *input-offset* (length *input-bytes*)))
     (let* ((available (- (length *input-bytes*) *input-offset*))
            (count (min available (length buffer))))
       (replace buffer *input-bytes* :start2 *input-offset*
                :end2 (+ *input-offset* count))
       (incf *input-offset* count)
       (when (= *input-offset* (length *input-bytes*))
         (setq *input-bytes* nil
               *input-offset* 0))
       (values count :data)))
    (*resize-pending-p*
     (setq *resize-pending-p* nil)
     (values 0 :resize))
    (t (values 0 :timeout))))

(defun make-terminal-driver (xterm-terminal)
  "Create a TERM:TERMINAL whose output goes to XTERM-TERMINAL."
  (tty::make-terminal
   :dimensions (lambda ()
                 (xterm:terminal-size xterm-terminal))
   :reader #'editor-reader
   :writer (lambda (string)
             (xterm:terminal-write xterm-terminal string))))

;;;; Miser definition lookup

(defun definition-kind-candidates (thing)
  "Return Miser definition kinds to try for THING, most specific first."
  (let* ((macro (and (symbolp thing) (macro-function thing)))
         (function-kind
           (and (fboundp thing)
                (not macro)
                (if (typep (fdefinition thing) 'miser-mop:generic-function)
                    :generic-function
                    :function)))
         (variable-kind
           (and (symbolp thing) (boundp thing)
                (if (constantp thing) :constant :variable)))
         (primary
           (remove nil
                   (list (and macro :macro)
                         function-kind
                         (and (compiler-macro-function thing) :compiler-macro)
                         variable-kind
                         (and (symbolp thing) (find-class thing nil) :class)
                         (and (symbolp thing)
                              (miser-ext:type-name-p thing)
                              :type)))))
    (remove-duplicates
     (append primary
             '(:structure :condition :symbol-macro :setf-expander
               :method-combination :package))
     :test #'eql)))

(defun symbol-definition-source (thing)
  "Return (VALUES FILE POSITION KIND) for THING from Miser definition sources."
  (let ((kinds (definition-kind-candidates thing)))
    (loop for kind in kinds
          do (multiple-value-bind (file position)
                 (miser-ext:definition-source thing kind)
               (when (and file position)
                 (return-from symbol-definition-source
                   (values file position kind)))))
    (error "No definition source for ~S" thing)))

(defun absolute-pathname-p (pathname)
  (eq (first (pathname-directory pathname)) :absolute))

(defun resolve-definition-pathname (file)
  "Resolve recorded Miser source FILE to an available pathname."
  (let ((pathname (miser-ext:resolve-source-pathname file)))
    (when (null pathname)
      (error "No source file recorded for ~S" file))
    (let ((pathname (pathname pathname)))
      (when (absolute-pathname-p pathname)
        (return-from resolve-definition-pathname pathname))
      (let ((candidate (merge-pathnames pathname #p"/miser/")))
        (if (probe-file candidate)
            candidate
            (merge-pathnames pathname *default-pathname-defaults*))))))

(defun byte-offset-position (pathname offset)
  "Return (VALUES LINE COLUMN) for zero-based UTF-8 byte OFFSET in PATHNAME.
LINE and COLUMN are zero-based editor coordinates; COLUMN counts characters."
  (when (or (not (integerp offset)) (minusp offset))
    (error "Invalid source offset: ~S" offset))
  (with-open-file (stream pathname :direction :input
                                   :element-type '(unsigned-byte 8))
    (let ((line 0)
          (seen 0)
          (line-bytes (make-array 32 :element-type '(unsigned-byte 8)
                                     :fill-pointer 0 :adjustable t)))
      (loop
        (when (= seen offset)
          (let ((column
                  (if (zerop (length line-bytes))
                      0
                      (length (miser-ext:octets-to-string
                               (copy-seq line-bytes))))))
            (return (values line column))))
        (let ((byte (read-byte stream nil nil)))
          (unless byte
            (error "Source offset ~D is beyond the end of ~A"
                   offset pathname))
          (if (= byte 10)
              (progn
                (setf (fill-pointer line-bytes) 0)
                (incf line))
              (vector-push-extend byte line-bytes))
          (incf seen))))))

(defun resolve-symbol-target (symbol)
  "Return (VALUES PATHNAME LINE COLUMN) for SYMBOL's Miser definition."
  (multiple-value-bind (file position kind)
      (symbol-definition-source symbol)
    (declare (ignore kind))
    (let ((pathname (resolve-definition-pathname file)))
      (unless (probe-file pathname)
        (error "Source file for ~S does not exist: ~A" symbol pathname))
      (multiple-value-bind (line column)
          (byte-offset-position pathname position)
        (values pathname line column)))))

;;;; Target opening and editor entry

(defun ensure-frame (terminal)
  "Return the upstream persistent session frame bound to TERMINAL."
  (let ((frame (or base::*editor-session-frame*
                   (setf base::*editor-session-frame*
                         (base::make-frame terminal)))))
    (base::resume-frame-session frame terminal)
    frame))

(defun open-target (frame target)
  (cond
    ((or (stringp target) (pathnamep target))
     (base:find-file frame target
                     (base::default-file-directory)))
    ((symbolp target)
     (multiple-value-bind (pathname line column)
         (resolve-symbol-target target)
       (base:find-file frame pathname (base::default-file-directory))
       (base::move-primary frame (cons line column))))
    (t
     (error "ED target must be a file name, pathname, symbol, or NIL: ~S"
            target)))
  nil)

(defun start (&optional target)
  "Enter or resume the Second-Climacs terminal editor in xterm.js.
With a non-NIL TARGET, open a file name/pathname or the Miser definition of a
symbol before entering the editor.  `(ed)` and `(ed nil)` only resume the
persistent editor session."
  (let ((xterm-terminal xterm:*terminal*))
    (unless xterm-terminal
      (error "No xterm.js terminal is attached."))
    (let* ((terminal (make-terminal-driver xterm-terminal))
           (frame (ensure-frame terminal)))
      (when target
        (open-target frame target))
      (reset-input)
      (xterm:editor-input-clear)
      (xterm:set-editor-input-active t)
      (repl:set-resize-handler #'mark-resize)
      (let ((repl::*prompt-suspended-p* t))
        (unwind-protect
             (progn
               (xterm:terminal-write xterm-terminal tty::+enter-screen+)
               (unwind-protect
                    (base::run-editor terminal)
                 (ignore-errors
                   (xterm:terminal-write xterm-terminal tty::+leave-screen+))))
          (xterm:set-editor-input-active nil)
          (xterm:editor-input-clear)
          (reset-input)
          (repl:set-input-handler nil)
          (repl:set-resize-handler nil))))
    (values)))

(setf repl::*ed-entry* #'start)
