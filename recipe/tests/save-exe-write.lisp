(load (merge-pathnames "save-core-probe.lisp" *load-truename*))
(let ((prefix (sb-ext:posix-getenv "PREFIX")))
  (unless (and prefix (plusp (length prefix)))
    (error "PREFIX must be set: the executable is saved into $PREFIX/bin"))
  (sb-ext:save-lisp-and-die
   (concatenate 'string prefix "/bin/probe-exe"
                #+win32 ".exe"
                #-win32 "")
   :executable t
   :toplevel (lambda () (probe-check) (sb-ext:exit :code 0))))
