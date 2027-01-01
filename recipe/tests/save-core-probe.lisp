;; Save an image as a core and as an executable, as downstream packages do.
(defun probe-fib (n) (if (< n 2) n (+ (probe-fib (- n 1)) (probe-fib (- n 2)))))
(defun probe-check ()
  (assert (= (probe-fib 20) 6765))
  (format t "probe ok ~a~%" (probe-fib 20)))
