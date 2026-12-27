;;;; miser-compat.lisp --- UIOP subset on Miser for unmodified upstream sources.

(defpackage #:uiop
  (:use #:cl)
  (:export
   #:getcwd
   #:directory-files
   #:subdirectories
   #:directory-exists-p
   #:pathname-directory-pathname
   #:ensure-directory-pathname
   #:subpathp
   #:split-string
   #:absolute-pathname-p
   #:with-temporary-file
   #:xdg-config-home))

(in-package #:uiop)

(defun getcwd ()
  "Return the current working directory."
  (current-directory))

(defun directory-pathname-p (pathname)
  (let ((pathname (pathname pathname)))
    (and (null (pathname-name pathname))
         (null (pathname-type pathname)))))

(defun pathname-directory-pathname (pathname)
  "Return a directory pathname for PATHNAME's directory component."
  (let ((pathname (pathname pathname)))
    (make-pathname :directory (or (pathname-directory pathname) '(:relative))
                   :name nil :type nil :defaults pathname)))

(defun ensure-directory-pathname (pathname)
  "Coerce PATHNAME to a directory pathname."
  (let ((pathname (pathname pathname)))
    (if (directory-pathname-p pathname)
        pathname
        (make-pathname :directory (append (or (pathname-directory pathname) '(:relative))
                                          (list (file-namestring pathname)))
                       :name nil :type nil :defaults pathname))))

(defun directory-exists-p (pathname)
  "Return the truename of PATHNAME when it names a directory, else NIL."
  (handler-case
      (let ((true (probe-file (ensure-directory-pathname pathname))))
        (and true (directory-pathname-p true) true))
    (error () nil)))

(defun directory-entries (directory)
  (handler-case
      (directory (merge-pathnames
                  (make-pathname :name :wild :type :wild :version :wild)
                  (ensure-directory-pathname directory)))
    (error () nil)))

(defun directory-files (directory)
  "Return the non-directory entries of DIRECTORY."
  (remove-if #'directory-pathname-p (directory-entries directory)))

(defun subdirectories (directory)
  "Return directory pathnames inside DIRECTORY."
  (remove-if-not #'directory-pathname-p (directory-entries directory)))

(defun subpathp (pathname root)
  "True when PATHNAME is inside ROOT."
  (let* ((path (pathname-directory (pathname pathname)))
         (base (pathname-directory (pathname root))))
    (and (>= (length path) (length base))
         (equal (subseq path 0 (length base)) base))))

(defun absolute-pathname-p (pathname)
  "True when PATHNAME has an absolute directory component."
  (eq (first (pathname-directory (pathname pathname))) :absolute))

(defun split-string (string &key (separator #\Space) (omit-empty-p nil))
  "Split STRING on the character or separator list SEPARATOR."
  (let* ((separators (if (listp separator) separator (list separator)))
         (parts '())
         (start 0))
    (loop for index from 0 to (length string)
          when (or (= index (length string))
                   (member (char string index) separators :test #'char=))
            do (let ((part (subseq string start index)))
                 (unless (and omit-empty-p (zerop (length part)))
                   (push part parts)))
               (setf start (1+ index)))
    (nreverse parts)))

(defun temporary-file-pathname (type)
  (let ((directory #p"/tmp/"))
    (merge-pathnames
     (make-pathname :name (format nil "climacs-~D-~D"
                                  (get-universal-time) (random 1000000000))
                    :type type)
     directory)))

(defmacro with-temporary-file ((&key (stream 'stream) (pathname 'pathname)
                                     (type "tmp") (external-format :utf-8)
                                     (direction :output))
                               &body body)
  "Bind STREAM and PATHNAME for a temporary file and delete it afterwards."
  (let ((path-var (gensym "PATH"))
        (stream-var (gensym "STREAM")))
    `(let ((,path-var (temporary-file-pathname ,type)))
       (let ((,pathname ,path-var))
         (let ((,stream-var (open ,path-var :direction ,direction
                                             :if-exists :supersede
                                             :if-does-not-exist :create
                                             :external-format ,external-format)))
           (let ((,stream ,stream-var))
             (unwind-protect (progn (let () ,@body) (values))
               (close ,stream-var)
               (when (probe-file ,path-var)
                 (ignore-errors (delete-file ,path-var))))))))))

(defun xdg-config-home (&rest parts)
  "Return a pathname under the user's configuration directory."
  (merge-pathnames
   (make-pathname :directory (cons :relative parts))
   (merge-pathnames #p".config/" (user-homedir-pathname))))
