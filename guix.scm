;; Everything a contributor needs, and everything CI needs. No network at build time.
;;
;;   guix shell -D -f guix.scm -- make check

(use-modules (gnu packages base)
             (gnu packages bash)
             (gnu packages guile)
             (gnu packages python)
             (gnu packages python-xyz)
             (guix build-system trivial)
             (guix gexp)
             (guix packages))

(package
  (name "eutopia-cordis-dev")
  (version "0")
  (source #f)
  (build-system trivial-build-system)
  (arguments
   (list #:builder #~(mkdir-p (string-append #$output "/share"))))
  (inputs (list gnu-make
                bash-minimal
                guile-3.0
                python
                python-mkdocs
                python-mkdocs-material
                python-pymdown-extensions))
  (synopsis "Development environment for the composition contract")
  (description
   "Guile, and the Python interpreter the document checks use. A test suite that needed
more than this would be testing more than the contract.")
  (home-page "https://example.invalid")
  (license #f))
