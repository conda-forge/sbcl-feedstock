(load (merge-pathnames "save-core-probe.lisp" *load-truename*))
(sb-ext:save-lisp-and-die "probe.core")
