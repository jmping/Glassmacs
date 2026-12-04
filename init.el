;;; init.el --- Glassmacs isolated entry point -*- lexical-binding: t; -*-

(defun glassmacs--configure-native-compilation ()
  "Restrict native code to trusted directories and disable runtime compilation.
Inside the macOS app bundle only the bundle's own native-lisp directory is
used.  Elsewhere (a source checkout run with another Emacs), keep only the
existing directories the user cannot write, such as a distribution's
system native-lisp directory: built-in libraries still load natively,
while user-writable caches such as eln-cache stay excluded.
`LaunchConfiguration.nativeCompilationPolicy' in the Swift launcher
applies the same policy and must be kept in sync."
  (when (boundp 'native-comp-jit-compilation)
    (setq native-comp-jit-compilation nil))
  (when (boundp 'native-comp-enable-subr-trampolines)
    (setq native-comp-enable-subr-trampolines nil))
  (when (boundp 'native-comp-eln-load-path)
    (setq native-comp-eln-load-path
          (let* ((contents (expand-file-name "../../" data-directory))
                 (native-lisp
                  (expand-file-name "Frameworks/native-lisp/" contents)))
            (if (and (eq system-type 'darwin)
                     (file-readable-p (expand-file-name "Info.plist" contents))
                     (file-directory-p native-lisp))
                (list (file-name-as-directory
                       (file-truename native-lisp)))
              (let (trusted)
                (dolist (directory native-comp-eln-load-path)
                  (when (and (file-directory-p directory)
                             (not (file-writable-p directory)))
                    (push directory trusted)))
                (nreverse trusted)))))))

(glassmacs--configure-native-compilation)

(defun glassmacs--packaged-emacs-p ()
  "Whether the loaded configuration resides inside a macOS app bundle.
Use the configuration's own path, not Emacs's `data-directory': upstream
Emacs can locate its data several directories below Contents/Resources."
  (let ((root (or (and load-file-name (file-name-directory load-file-name))
                  (bound-and-true-p glassmacs-root))))
    (and (eq system-type 'darwin)
         root
         (file-readable-p (expand-file-name "../../Info.plist" root)))))

(defun glassmacs--skip-upstream-repository-probe (&rest _args)
  "Do not query Git for the *Emacs source tree* in a packaged application.
GNU Emacs 31.1's `version.el' synchronously starts Git for these metadata
queries; a packaged release has no live source checkout to inspect.  This
does not disable Git, TRAMP, VC or repository inspection for user files."
  nil)

(defun glassmacs--configure-packaged-repository-probes ()
  "Avoid blocking the Cocoa event loop on upstream Emacs Git metadata.
Preserve version/build information embedded by the upstream Emacs build."
  (when (glassmacs--packaged-emacs-p)
    ;; version.el is an internal Emacs library and does not provide the
    ;; `version' feature on every supported Emacs build (notably 29.x).
    (load "version" t t)
    (dolist (function '(emacs-repository-version-git
                        emacs-repository-branch-git))
      (when (fboundp function)
        (unless (advice-member-p #'glassmacs--skip-upstream-repository-probe
                                 function)
          (advice-add function :override
                      #'glassmacs--skip-upstream-repository-probe))))))

(glassmacs--configure-packaged-repository-probes)

(defvar glassmacs-root
  (file-name-directory (or load-file-name buffer-file-name))
  "Directory containing the Glassmacs configuration.")

(add-to-list 'load-path (expand-file-name "lisp" glassmacs-root))
(require 'glassmacs)

;;; init.el ends here
