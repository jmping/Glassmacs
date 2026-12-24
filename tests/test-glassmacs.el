;;; test-glassmacs.el --- Glassmacs ERT tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'comint)
(defvar custom-file)
;; Declared by Cocoa Emacs only; make let-bindings dynamic on other builds.
(defvar ns-input-file)
(add-to-list 'load-path
             (expand-file-name "../lisp"
                               (file-name-directory (or load-file-name buffer-file-name))))
(require 'glassmacs)


(ert-deftest glassmacs-presentation-classifier-is-read-only ()
  (require 'glassmacs-presentation-model)
  (let ((document (generate-new-buffer "glassmacs-role-document"))
        (utility (generate-new-buffer "*Glassmacs Role Utility*"))
        (internal (generate-new-buffer " *glassmacs-role-internal*"))
        (source (generate-new-buffer "glassmacs-role-source"))
        (indirect nil))
    (unwind-protect
        (progn
          (with-current-buffer document
            (setq buffer-file-name "/tmp/notes.txt"))
          (setq indirect (make-indirect-buffer document "glassmacs-role-indirect" t))
          (with-current-buffer source
            (setq buffer-file-name "/tmp/analysis.R"))
          (should (eq (glassmacs-presentation-buffer-role document) 'document))
          (should (eq (glassmacs-presentation-buffer-role indirect) 'document))
          (should (eq (glassmacs-presentation-buffer-role source) 'r-source))
          (should (eq (glassmacs-presentation-buffer-role utility) 'utility))
          (should (eq (glassmacs-presentation-buffer-role internal) 'internal))
          (should (equal (buffer-name document) "glassmacs-role-document")))
      (when (buffer-live-p indirect) (kill-buffer indirect))
      (dolist (buffer (list document utility internal source))
        (when (buffer-live-p buffer) (kill-buffer buffer))))
    (should-not (glassmacs-presentation-buffer-role document))))

(ert-deftest glassmacs-presentation-classifier-special-roles ()
  (require 'glassmacs-presentation-model)
  (let ((console (generate-new-buffer "*glassmacs-role-console*"))
        (help (generate-new-buffer "*R Help*"))
        (preferences (generate-new-buffer "*Customize Group: glassmacs*")))
    (unwind-protect
        (progn
          (with-current-buffer console
            (let ((parent (get 'inferior-ess-r-mode 'derived-mode-parent)))
              (unwind-protect
                  (progn
                    (put 'inferior-ess-r-mode 'derived-mode-parent 'fundamental-mode)
                    (setq major-mode 'inferior-ess-r-mode)
                    (should (eq (glassmacs-presentation-buffer-role console)
                                'r-console)))
                (put 'inferior-ess-r-mode 'derived-mode-parent parent))))
          (should (eq (glassmacs-presentation-buffer-role help) 'r-help))
          (should (eq (glassmacs-presentation-buffer-role preferences)
                      'preferences)))
      (dolist (buffer (list console help preferences))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest glassmacs-presentation-view-requires-current-tab ()
  "A stale or hidden-tab view cannot satisfy presentation reuse."
  (require 'glassmacs-presentation-model)
  (save-window-excursion
    (let ((buffer (generate-new-buffer " *glassmacs-tab-identity*")))
      (unwind-protect
          (progn
            (delete-other-windows)
            (switch-to-buffer buffer)
            (let ((window (selected-window)))
              (should (glassmacs-presentation-current-tab-view-p window))
              (cl-letf (((symbol-function 'glassmacs-presentation-current-tab-view-p)
                         (lambda (_window) nil)))
                (should-not (glassmacs-presentation-view-suitable-p
                             window buffer 'open 'reuse-current)))))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest glassmacs-presentation-find-suitable-view-skips-unsuitable-first-view ()
  "Search all visible views rather than trusting the first buffer window."
  (require 'glassmacs-presentation-model)
  (save-window-excursion
    (let ((buffer (generate-new-buffer " *glassmacs-multiview*")))
      (unwind-protect
          (progn
            (delete-other-windows)
            (switch-to-buffer buffer)
            (let* ((first (selected-window))
                   (second (split-window-right)))
              (set-window-buffer second buffer)
              (should-not (glassmacs-presentation-view-suitable-p
                           first buffer 'open 'new-frame))
              (should (eq (glassmacs-presentation-find-suitable-view
                           buffer 'open 'reuse-current)
                          first))
              (should-not (glassmacs-presentation-find-suitable-view
                           buffer 'open 'new-frame))
              (should-not (glassmacs-presentation-find-suitable-view
                           buffer 'move 'reuse-current))
              (should (eq (selected-window) first))))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest glassmacs-presentation-policy-actions-are-pure ()
  (require 'glassmacs-presentation-model)
  (should (eq (glassmacs-presentation-policy-action 'open 'new-frame 'document)
              'new-frame))
  (should (eq (glassmacs-presentation-policy-action 'new-view 'new-frame 'r-console)
              'new-frame))
  (should (eq (glassmacs-presentation-policy-action 'tab nil 'document)
              'new-tab))
  (should (eq (glassmacs-presentation-policy-action 'split nil 'document)
              'split-below))
  (should (eq (glassmacs-presentation-policy-action 'replace nil 'r-help)
              'replace))
  (should-error (glassmacs-presentation-policy-action 'unknown nil 'document)
                :type 'user-error))

(ert-deftest glassmacs-presentation-suitability-respects-intent-and-destination ()
  (require 'glassmacs-presentation-model)
  (save-window-excursion
    (let ((buffer (generate-new-buffer "glassmacs-role-view")))
      (unwind-protect
          (progn
            (delete-other-windows)
            (switch-to-buffer buffer)
            (let ((window (selected-window)))
              (should (glassmacs-presentation-view-suitable-p
                       window buffer 'open 'new-frame))
              (should (glassmacs-presentation-view-suitable-p
                       window buffer 'focus 'reuse-current (selected-frame)))
              (should-not (glassmacs-presentation-view-suitable-p
                           window buffer 'new-view 'new-frame))
              (should-not (glassmacs-presentation-view-suitable-p
                           window buffer 'move 'new-frame))
              (should-not (glassmacs-presentation-view-suitable-p
                           window buffer 'open 'new-frame 'different-frame))
              (should-not (glassmacs-presentation-view-suitable-p
                           window (get-buffer-create " *other-role*")
                           'open 'reuse-current))
              (let ((other (split-window-right)))
                (should (window-live-p other))
                (should-not (glassmacs-presentation-view-suitable-p
                             window buffer 'open 'new-frame))
                (delete-window other))))
        (when (buffer-live-p buffer) (kill-buffer buffer))
        (when (get-buffer " *other-role*") (kill-buffer " *other-role*"))))))

(ert-deftest glassmacs-toolbar-replacement-pngs-are-present ()
  (should (file-directory-p glassmacs-toolbar-image-directory))
  (dolist (item glassmacs-aquamacs-toolbar-items)
    (when (= (length item) 4)
      (let* ((stem (nth 3 item))
             (path (expand-file-name (concat stem ".png")
                                     glassmacs-toolbar-image-directory)))
        (should (file-readable-p path))
        (with-temp-buffer
          (set-buffer-multibyte nil)
          (insert-file-contents-literally path)
          (should (equal (cl-subseq (string-to-list (buffer-string)) 0 8)
                         '(137 80 78 71 13 10 26 10))))))))

(ert-deftest glassmacs-aquamacs-toolbar-has-upstream-general-order ()
  (should
   (equal (mapcar #'car glassmacs-aquamacs-toolbar-items)
          '(new open recent close revert save save-as print separator-1
                undo redo cut copy paste search spelling separator-2
                duplicate preferences help))))

(ert-deftest glassmacs-aquamacs-toolbar-map-dispatches-document-commands ()
  (let ((map (glassmacs-aquamacs-toolbar-map)))
    (should (eq (lookup-key map [new]) 'glassmacs-new-document))
    (should (eq (lookup-key map [open])
                'glassmacs-open-document-from-toolbar))
    (should (eq (lookup-key map [close]) 'glassmacs-close-document))
    (should (eq (lookup-key map [save-as])
                'glassmacs-save-document-as-prompt))
    (should (eq (lookup-key map [search]) 'isearch-forward))
    (should (eq (lookup-key map [preferences]) 'customize))))

(ert-deftest glassmacs-aquamacs-toolbar-install-respects-preferences ()
  (with-temp-buffer
    (let ((glassmacs-aquamacs-toolbar-enabled nil))
      (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
                ((symbol-function 'tool-bar-mode)
                 (lambda (&rest _) (error "Toolbar should be disabled"))))
        (glassmacs-aquamacs-toolbar-install)))))
(ert-deftest glassmacs-bundled-ess-does-not-trigger-installation ()
  (let ((glassmacs-bundled-ess-directory nil))
   (cl-letf (((symbol-function 'package-installed-p) (lambda (_package) nil))
            ((symbol-function 'locate-library)
             (lambda (name &rest _)
               (when (equal name "ess-site") "/bundle/ess-site.el"))))
    (should-not (memq 'ess (glassmacs-missing-optional-packages)))
    (should (memq 'markdown-mode (glassmacs-missing-optional-packages))))))

(ert-deftest glassmacs-missing-ess-remains-installable ()
  (let ((glassmacs-bundled-ess-directory nil))
   (cl-letf (((symbol-function 'package-installed-p) (lambda (_package) nil))
            ((symbol-function 'locate-library) (lambda (&rest _) nil)))
    (should (memq 'ess (glassmacs-missing-optional-packages))))))

(ert-deftest glassmacs-new-buffer-in-mode-creates-distinct-mode-buffer ()
  (let (buffer)
    (unwind-protect
        (progn
          (setq buffer (glassmacs-new-buffer-in-mode 'emacs-lisp-mode))
          (should (buffer-live-p buffer))
          (with-current-buffer buffer
            (should (eq major-mode 'emacs-lisp-mode))
            (should-not buffer-file-name)))
      (when (buffer-live-p buffer) (kill-buffer buffer)))))

(ert-deftest glassmacs-new-buffer-in-mode-rejects-unknown-mode ()
  (should-error (glassmacs-new-buffer-in-mode 'glassmacs-not-real-mode)
                :type 'user-error))

(ert-deftest glassmacs-mode-chooser-excludes-missing-optional-modes ()
  (cl-letf (((symbol-function 'locate-library)
             (lambda (name &rest _)
               (unless (equal name "markdown-mode") "available"))))
    (unless (fboundp 'markdown-mode)
      (should-not (assoc "Markdown" (glassmacs--available-major-modes))))))

(ert-deftest glassmacs-r-send-paragraph-submits-region-without-moving-point ()
  (with-temp-buffer
    (insert "x <- 1\ny <- 2\n\nz <- 3\n")
    (goto-char (point-min))
    (forward-line 1)
    (let ((original (point))
          (glassmacs-r-queue-editor-submissions t)
          submitted)
      (cl-letf (((symbol-function 'glassmacs-r-resolve-source-target)
                 (lambda () 'mock-session))
               ((symbol-function 'glassmacs-queue-submit)
                 (lambda (source _session origin)
                   (should (eq (plist-get origin :operation) 'paragraph))
                   (setq submitted source))))
        (glassmacs-r-send-paragraph))
      (should (equal submitted "x <- 1\ny <- 2\n"))
      (should (= (point) original)))))

(ert-deftest glassmacs-r-execution-uses-explicit-session-target ()
  (with-temp-buffer
    (setq-local glassmacs-r-target-session "R-2")
    (let (observed)
      (cl-letf (((symbol-function 'glassmacs-r-resolve-source-target)
                 (lambda () 'test-session))
                ((symbol-function 'glassmacs-session-name)
                 (lambda (_) "R-process-2")))
        (glassmacs-r--with-target
         (lambda () (setq observed ess-local-process-name))))
      (should (equal observed "R-process-2")))))

(ert-deftest glassmacs-r-execution-rejects-stale-explicit-target ()
  (with-temp-buffer
    (setq-local glassmacs-r-target-session "gone")
    (let ((called nil))
      (cl-letf (((symbol-function 'glassmacs-r-resolve-source-target)
                 (lambda () (user-error "Session gone"))))
        (should-error
         (glassmacs-r--with-target (lambda () (setq called t)))
         :type 'user-error))
      (should-not called))))

(ert-deftest glassmacs-r-toolbar-offers-run-paragraph ()
  (should (eq (nth 2 (assq 'glassmacs-run-paragraph
                           glassmacs-r-ui--toolbar-actions))
              'glassmacs-r-send-paragraph)))

(ert-deftest glassmacs-r-menus-offer-preferences ()
  (dolist (menu (list glassmacs-r-ui-source-menu
                      glassmacs-r-ui-console-menu))
    (should (eq (lookup-key menu [preferences])
                'glassmacs-r-open-preferences))))

(ert-deftest glassmacs-r-source-menu-offers-run-paragraph ()
  (should (eq (lookup-key glassmacs-r-ui-source-menu [paragraph])
              'glassmacs-r-send-paragraph)))

(ert-deftest glassmacs-r-source-and-console-menus-have-distinct-actions ()
  (should (eq (lookup-key glassmacs-r-ui-source-menu [line])
              'glassmacs-r-send-line))
  (should (eq (lookup-key glassmacs-r-ui-source-menu [buffer])
              'glassmacs-r-send-buffer))
  (should (eq (lookup-key glassmacs-r-ui-console-menu [interrupt])
              'glassmacs-r-interrupt)))

(ert-deftest glassmacs-r-toolbar-has-relevant-command-bindings ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (cl-letf (((symbol-function 'glassmacs-r-ui--source-buffer-p)
               (lambda () t)))
      (glassmacs-r-ui--enable-toolbar))
    (should (eq (lookup-key tool-bar-map [glassmacs-run-line])
                'glassmacs-r-send-line))
    (should (eq (lookup-key tool-bar-map [glassmacs-run-buffer])
                'glassmacs-r-send-buffer))
    (should (local-variable-p 'tool-bar-map))))

(ert-deftest glassmacs-r-mode-map-installed-for-r-buffer ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (cl-letf (((symbol-function 'glassmacs-r-ui--source-buffer-p)
               (lambda () t)))
      (glassmacs-r-ui--install-controls))
    (should (eq (lookup-key (current-local-map) [menu-bar glassmacs-r])
                glassmacs-r-ui-source-menu))))

(ert-deftest glassmacs-r-mode-map-installed-for-console-buffer ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (cl-letf (((symbol-function 'glassmacs-r-ui--source-buffer-p)
               (lambda () nil)))
      (glassmacs-r-ui--install-controls))
    (should (eq (lookup-key (current-local-map) [menu-bar glassmacs-r])
                glassmacs-r-ui-console-menu))))

(ert-deftest glassmacs-r-toolbar-uses-shared-commands ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (cl-letf (((symbol-function 'glassmacs-r-ui--source-buffer-p)
               (lambda () t)))
      (let ((map (glassmacs-r-ui--toolbar-map)))
        (should (eq (lookup-key map [glassmacs-run-line])
                    'glassmacs-r-send-line))
        (should (eq (lookup-key map [glassmacs-run-selection])
                    'glassmacs-r-send-region))
        (should (eq (lookup-key map [glassmacs-run-function])
                    'glassmacs-r-send-function))
        (should (eq (lookup-key map [glassmacs-run-buffer])
                    'glassmacs-r-send-buffer))
        (should (eq (lookup-key map [glassmacs-new-console])
                    'glassmacs-r-new-console))))))

(ert-deftest glassmacs-r-console-launch-is-available-without-session ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (cl-letf (((symbol-function 'glassmacs-r-ui--source-buffer-p)
               (lambda () t)))
      (let ((map (glassmacs-r-ui--toolbar-map)))
        (should (eq (lookup-key map [glassmacs-new-console])
                    'glassmacs-r-new-console))))))

(ert-deftest glassmacs-r-source-toolbar-separates-new-link-and-show ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (cl-letf (((symbol-function 'glassmacs-r-ui--source-buffer-p)
               (lambda () t)))
      (let ((map (glassmacs-r-ui--toolbar-map)))
        (should (eq (lookup-key map [glassmacs-new-console])
                    'glassmacs-r-new-console))
        (should (eq (lookup-key map [glassmacs-link-console])
                    'glassmacs-r-select-session))
        (should (eq (lookup-key map [glassmacs-show-console])
                    'glassmacs-r-inspect-session))))))

(ert-deftest glassmacs-preferences-default-to-new-frame-on-macos ()
  (when (eq system-type 'darwin)
    (should (eq (default-value 'glassmacs-preferences-opening-policy)
                'new-frame))))

(ert-deftest glassmacs-r-console-toolbar-has-console-only-actions ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (cl-letf (((symbol-function 'glassmacs-r-ui--source-buffer-p)
               (lambda () nil)))
      (let ((map (glassmacs-r-ui--toolbar-map)))
        (should (eq (lookup-key map [glassmacs-interrupt])
                    'glassmacs-r-interrupt))
        (should (eq (lookup-key map [glassmacs-history])
                    'glassmacs-r-ui-previous-input-or-line))
        (should-not (lookup-key map [glassmacs-run-buffer]))))))

(ert-deftest glassmacs-r-toolbar-disabled-preference-restores-default ()
  (with-temp-buffer
    (emacs-lisp-mode)
    (let ((glassmacs-r-show-toolbar nil))
      (setq-local tool-bar-map (make-sparse-keymap))
      (glassmacs-r-ui--install-controls)
      (should-not (local-variable-p 'tool-bar-map))
      (should (eq (lookup-key (current-local-map) [menu-bar glassmacs-r])
                  glassmacs-r-ui-console-menu)))))

(ert-deftest glassmacs-r-start-and-target-binds-originating-source ()
  (let ((origin (generate-new-buffer " *glassmacs-start-target*"))
        (glassmacs-r-target-session nil))
    (unwind-protect
        (with-current-buffer origin
          (cl-letf (((symbol-function 'glassmacs-r-start-session)
                     (lambda () "R-test"))
                    ((symbol-function 'glassmacs-r-select-session)
                     (lambda (id) (setq glassmacs-r-target-session id)))
                    ((symbol-function 'derived-mode-p)
                     (lambda (&rest _) t)))
            (should (equal (glassmacs-r-start-and-target-session) "R-test"))
            (should (equal glassmacs-r-target-session "R-test"))))
      (kill-buffer origin))))

(ert-deftest glassmacs-r-start-and-target-does-not-replace-target-on-failure ()
  (with-temp-buffer
    (setq-local glassmacs-r-target-session "R-existing")
    (cl-letf (((symbol-function 'glassmacs-r-start-session)
               (lambda () (user-error "R missing"))))
      (should-error (glassmacs-r-start-and-target-session) :type 'user-error)
      (should (equal glassmacs-r-target-session "R-existing")))))

(ert-deftest glassmacs-r-source-menu-offers-session-workflows ()
  (should (eq (lookup-key glassmacs-r-ui-source-menu [start])
              'glassmacs-r-start-and-target-session))
  (should (eq (lookup-key glassmacs-r-ui-source-menu [show-target])
              'glassmacs-r-show-target-session))
  (should (eq (lookup-key glassmacs-r-ui-source-menu [clear-target])
              'glassmacs-r-clear-session-target))
  (should (eq (lookup-key glassmacs-r-ui-console-menu [list-sessions])
              'glassmacs-r-list-sessions)))

(ert-deftest glassmacs-unsaved-documents-exclude-internal-buffers ()
  (let ((doc (generate-new-buffer "Untitled-Glassmacs-Test"))
        (internal (generate-new-buffer "*Glassmacs-Test-Internal*")))
    (unwind-protect
        (progn
          (with-current-buffer doc
            (insert "unsaved R code"))
          (with-current-buffer internal
            (insert "internal state"))
          (should (memq doc (glassmacs--modified-document-buffers)))
          (should-not (memq internal (glassmacs--modified-document-buffers))))
      (kill-buffer doc)
      (kill-buffer internal))))

(ert-deftest glassmacs-unsaved-documents-ignore-unmodified-buffers ()
  (with-temp-buffer
    (rename-buffer "Glassmacs-Unmodified-Test" t)
    (should-not (glassmacs--document-buffer-needs-saving-p
                 (current-buffer)))))

(ert-deftest glassmacs-save-document-as-delegates-to-native-write-file ()
  (with-temp-buffer
    (let (destination)
      (cl-letf (((symbol-function 'write-file)
                 (lambda (name &rest _) (setq destination name))))
        (glassmacs-save-document-as "/tmp/glassmacs-test.R")
        (should (equal destination "/tmp/glassmacs-test.R"))))))

(ert-deftest glassmacs-save-document-as-rejects-empty-destination ()
  (with-temp-buffer
    (should-error (glassmacs-save-document-as "") :type 'user-error)))

(ert-deftest glassmacs-configuration-loads ()
  (dolist (feature '(glassmacs glassmacs-core glassmacs-keys glassmacs-r
                     glassmacs-sessions glassmacs-r-ui glassmacs-remote
                     glassmacs-documents glassmacs-frames glassmacs-macos
                     glassmacs-diagnostics glassmacs-shiny
                     glassmacs-appearance))
    (should (featurep feature))))

;; Several lifecycle tests stand in symbols such as `a' or `hid' for frames.
;; Code that enumerates a frame's windows would signal on those, so give
;; mock frames an empty window list and delegate real frames unchanged.
(defun glassmacs-test--mock-frame-window-list (original)
  "Return a `window-list' replacement wrapping ORIGINAL for mock frames."
  (lambda (&optional frame &rest args)
    (if (and frame (symbolp frame) (not (memq frame '(t visible))))
        nil
      (apply original frame args))))

(defmacro glassmacs-test-with-close-event (frames visible &rest body)
  "Run BODY with mocked FRAMES, of which VISIBLE are visible."
  (declare (indent 2))
  `(let ((system-type 'darwin)
         (glassmacs--hidden-final-frame nil)
         (visible-now (copy-sequence ,visible))
         hidden)
     (cl-letf (((symbol-function 'frame-list) (lambda () ,frames))
               ((symbol-function 'window-list)
                (glassmacs-test--mock-frame-window-list
                 (symbol-function 'window-list)))
               ((symbol-function 'frame-live-p)
                (lambda (candidate) (memq candidate ,frames)))
               ((symbol-function 'frame-visible-p)
                (lambda (candidate) (and (memq candidate visible-now) t)))
               ((symbol-function 'frame-parent) (lambda (_candidate) nil))
               ((symbol-function 'frame-parameter) (lambda (&rest _) nil))
               ((symbol-function 'display-graphic-p) (lambda (&optional _) t))
               ((symbol-function 'event-start) (lambda (event) event))
               ((symbol-function 'posn-window) (lambda (event) event))
               ((symbol-function 'make-frame-invisible)
                (lambda (candidate &rest _)
                  (setq hidden candidate
                        visible-now (delq candidate visible-now)))))
       ,@body)))

(ert-deftest glassmacs-macos-cocoa-close-of-final-frame-does-not-quit ()
  (glassmacs-test-with-close-event '(a) '(a)
    (let (original-called)
      (should-not (glassmacs--handle-delete-frame-preserving-app
                   (lambda (_event) (setq original-called t)) 'a))
      (should-not original-called)
      (should (eq hidden 'a))
      (should (eq glassmacs--hidden-final-frame 'a)))))

(ert-deftest glassmacs-macos-cocoa-close-of-nonfinal-frame-uses-original ()
  (glassmacs-test-with-close-event '(a b) '(a b)
    (let (original-event)
      (glassmacs--handle-delete-frame-preserving-app
       (lambda (event) (setq original-event event)) 'a)
      (should (eq original-event 'a))
      (should-not hidden))))

(ert-deftest glassmacs-macos-cocoa-close-with-only-hidden-others-hides ()
  (glassmacs-test-with-close-event '(a b) '(a)
    (glassmacs--handle-delete-frame-preserving-app #'ignore 'a)
    (should (eq hidden 'a))))

;; The installer is darwin-gated, so run it with a simulated Cocoa system
;; and restore global advice and hooks afterwards (Linux batch Emacs lacks them).
(defmacro glassmacs-test-with-installed-lifecycle (&rest body)
  "Run BODY after installing the lifecycle on a simulated darwin system."
  (declare (indent 0))
  `(let ((pre-command-hook pre-command-hook)
         (post-command-hook post-command-hook)
         (after-make-frame-functions after-make-frame-functions)
         (had-handle (advice-member-p
                      #'glassmacs--handle-delete-frame-preserving-app
                      'handle-delete-frame))
         (had-delete (advice-member-p
                      #'glassmacs--delete-frame-preserving-app 'delete-frame)))
     (unwind-protect
         (cl-letf (((symbol-function 'glassmacs--load-native-reopen-bridge)
                    #'ignore)
                   ((symbol-function 'glassmacs--install-reopen-event-handler)
                    #'ignore)
                   ((symbol-function
                     'glassmacs--install-native-preferences-command)
                    #'ignore)
                   ((symbol-function 'glassmacs--install-macos-menus)
                    #'ignore))
           (let ((system-type 'darwin))
             (glassmacs--install-macos-frame-lifecycle))
           ,@body)
       (unless had-handle
         (advice-remove 'handle-delete-frame
                        #'glassmacs--handle-delete-frame-preserving-app))
       (unless had-delete
         (advice-remove 'delete-frame
                        #'glassmacs--delete-frame-preserving-app)))))

(ert-deftest glassmacs-macos-lifecycle-advises-cocoa-close-handler ()
  (glassmacs-test-with-installed-lifecycle
    (should (advice-member-p #'glassmacs--handle-delete-frame-preserving-app
                             'handle-delete-frame))
    (should (advice-member-p #'glassmacs--delete-frame-preserving-app
                             'delete-frame))))

(ert-deftest glassmacs-macos-explicit-quit-is-not-intercepted ()
  (should-not (advice-member-p #'glassmacs--handle-delete-frame-preserving-app
                               'save-buffers-kill-emacs))
  (should-not (advice-member-p #'glassmacs--delete-frame-preserving-app
                               'save-buffers-kill-emacs)))

(ert-deftest glassmacs-macos-reopen-after-cocoa-close-shows-hidden-frame ()
  (glassmacs-test-with-close-event '(a) '(a)
    (glassmacs--handle-delete-frame-preserving-app #'ignore 'a)
    (let (shown)
      (cl-letf (((symbol-function 'make-frame-visible)
                 (lambda (f)
                   (setq shown f)
                   (push f visible-now)))
                ((symbol-function 'select-frame-set-input-focus) #'ignore))
        (glassmacs-reopen)
        (should (eq shown 'a))
        (should-not glassmacs--hidden-final-frame)))))

(ert-deftest glassmacs-macos-final-frame-close-keeps-process-frame ()
  (let ((system-type 'darwin)
        (frame 'glassmacs-test-frame)
        (glassmacs--hidden-final-frame nil)
        hidden
        deleted)
    (cl-letf (((symbol-function 'frame-list) (lambda () (list frame)))
              ((symbol-function 'frame-live-p) (lambda (candidate) (eq candidate frame)))
              ((symbol-function 'display-graphic-p) (lambda (&optional _candidate) t))
              ((symbol-function 'selected-frame) (lambda () frame))
              ((symbol-function 'make-frame-invisible)
               ;; Real Emacs signals an error for the sole frame unless FORCE.
               (lambda (candidate &optional force)
                 (unless force
                   (error "Attempt to make invisible the sole visible or iconified frame"))
                 (setq hidden candidate))))
      (should-not
       (glassmacs--delete-frame-preserving-app
        (lambda (&rest _arguments) (setq deleted t))
        frame))
      (should (eq hidden frame))
      (should (eq glassmacs--hidden-final-frame frame))
      (should-not deleted))))

(ert-deftest glassmacs-macos-closing-nonfinal-frame-deletes-only-that-frame ()
  (let ((system-type 'darwin)
        (frame 'glassmacs-test-frame)
        (other-frame 'glassmacs-test-other-frame)
        deleted)
    (cl-letf (((symbol-function 'frame-list)
               (lambda () (list frame other-frame)))
              ((symbol-function 'frame-live-p)
               (lambda (candidate) (memq candidate (list frame other-frame))))
              ((symbol-function 'display-graphic-p)
               (lambda (&optional _candidate) t)))
      (should
       (eq (glassmacs--delete-frame-preserving-app
            (lambda (candidate force)
              (setq deleted (list candidate force))
              'deleted)
            frame)
           'deleted))
      (should (equal deleted (list frame nil))))))

(ert-deftest glassmacs-macos-reopen-restores-hidden-frame-without-duplicating-it ()
  (let ((system-type 'darwin)
        (frame 'glassmacs-test-frame)
        (glassmacs--hidden-final-frame 'glassmacs-test-frame)
        visible
        focused
        created)
    (cl-letf (((symbol-function 'frame-live-p)
               (lambda (candidate) (eq candidate frame)))
              ((symbol-function 'frame-visible-p) (lambda (_frame) (and visible t)))
              ((symbol-function 'frame-parameter) (lambda (&rest _) nil))
              ((symbol-function 'make-frame-visible)
               (lambda (candidate) (setq visible candidate)))
              ((symbol-function 'select-frame-set-input-focus)
               (lambda (candidate) (setq focused candidate)))
              ((symbol-function 'make-frame-command)
               (lambda () (setq created t))))
      (glassmacs-reopen)
      (should (eq visible frame))
      (should (eq focused frame))
      (should-not created)
      (should-not glassmacs--hidden-final-frame))))

(ert-deftest glassmacs-macos-reopen-creates-replacement-when-show-stays-hidden ()
  "An invisible retained Cocoa window must not count as successful reopen."
  (let ((system-type 'darwin)
        (frame 'retained)
        (glassmacs--hidden-final-frame 'retained)
        shown created)
    (cl-letf (((symbol-function 'frame-live-p)
               (lambda (candidate) (eq candidate frame)))
              ((symbol-function 'frame-visible-p) (lambda (_candidate) nil))
              ((symbol-function 'frame-parameter) (lambda (&rest _) nil))
              ((symbol-function 'make-frame-visible)
               (lambda (candidate) (setq shown candidate)))
              ((symbol-function 'select-frame-set-input-focus)
               (lambda (&rest _) (error "Never focus a hidden window")))
              ((symbol-function 'make-frame-command)
               (lambda () (setq created t))))
      (glassmacs-reopen)
      (should (eq shown frame))
      (should created)
      (should (eq glassmacs--hidden-final-frame frame)))))

(ert-deftest glassmacs-macos-reopen-visible-frame-focus-error-does-not-duplicate ()
  "A visible restored document frame is not duplicated after a focus error."
  (let ((system-type 'darwin)
        (frame 'retained)
        (glassmacs--hidden-final-frame 'retained)
        visible created warning)
    (cl-letf (((symbol-function 'frame-live-p)
               (lambda (candidate) (eq candidate frame)))
              ((symbol-function 'frame-visible-p)
               (lambda (_candidate) (and visible t)))
              ((symbol-function 'make-frame-visible)
               (lambda (_candidate) (setq visible t)))
              ((symbol-function 'select-frame-set-input-focus)
               (lambda (&rest _) (error "Cocoa focus refused")))
              ((symbol-function 'display-warning)
               (lambda (&rest args) (setq warning args)))
              ((symbol-function 'make-frame-command)
               (lambda () (setq created t))))
      (glassmacs-reopen)
      (should visible)
      (should-not created)
      (should-not glassmacs--hidden-final-frame)
      (should warning))))

(ert-deftest glassmacs-macos-native-quit-event-uses-recovery-review ()
  "Cocoa application quit must not bypass the Save/Discard/Cancel path."
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin))
    (glassmacs--install-native-quit-event-handler)
    (should (eq (lookup-key global-map [ns-power-off])
                #'glassmacs-recovery-quit))))

(ert-deftest glassmacs-packaged-git-metadata-probes-are-disabled ()
  "A packaged Emacs must not synchronously query Git for upstream metadata."
  (load "version" t t)
  (let* ((functions '(emacs-repository-branch-git
                      emacs-repository-version-git))
         (existing (cl-loop for function in functions
                            when (fboundp function)
                            collect function))
         (previous (mapcar
                    (lambda (function)
                      (cons function
                            (advice-member-p
                             #'glassmacs--skip-upstream-repository-probe
                             function)))
                    existing)))
    (unwind-protect
        (cl-letf (((symbol-function 'glassmacs--packaged-emacs-p)
                   (lambda () t)))
          (glassmacs--configure-packaged-repository-probes)
          (dolist (function existing)
            (should (advice-member-p
                     #'glassmacs--skip-upstream-repository-probe function))
            ;; A live Git checkout is not required for this metadata lookup.
            (should-not (funcall function temporary-file-directory))))
      (dolist (entry previous)
        (unless (cdr entry)
          (advice-remove (car entry)
                         #'glassmacs--skip-upstream-repository-probe))))))

(ert-deftest glassmacs-packaged-detection-uses-configuration-bundle-path ()
  "The packaged detection must not depend on Emacs's data-directory layout."
  (let ((system-type 'darwin)
        (load-file-name "/tmp/Glassmacs.app/Contents/Resources/Glassmacs/init.el")
        inspected)
    (cl-letf (((symbol-function 'file-readable-p)
               (lambda (path) (setq inspected path) t)))
      (should (glassmacs--packaged-emacs-p))
      (should (equal inspected
                     "/tmp/Glassmacs.app/Contents/Info.plist")))))

(ert-deftest glassmacs-macos-reopen-creates-frame-when-none-was-retained ()
  (let ((system-type 'darwin)
        (glassmacs--hidden-final-frame nil)
        created)
    (cl-letf (((symbol-function 'make-frame-command)
               (lambda () (setq created t))))
      (glassmacs-reopen)
      (should created))))

(ert-deftest glassmacs-macos-reopen-event-uses-reopen-command ()
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin))
    (glassmacs--install-reopen-event-handler)
    (should (eq (lookup-key global-map [ns-new-frame])
                #'glassmacs-reopen))))

(ert-deftest glassmacs-macos-native-reopen-bridge-loads-from-bundle ()
  (let ((system-type 'darwin)
        (glassmacs-root "/Applications/Glassmacs.app/Contents/Resources/Glassmacs")
        (loaded nil))
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _frame) t))
              ((symbol-function 'file-readable-p)
               (lambda (path)
                 (string-suffix-p
                  "macos/libglassmacs-lifecycle.dylib" path)))
              ((symbol-function 'module-load)
               (lambda (path) (setq loaded path))))
      (glassmacs--load-native-reopen-bridge))
    (should (equal loaded
                   (expand-file-name
                    "macos/libglassmacs-lifecycle.dylib"
                    glassmacs-root)))))

(ert-deftest glassmacs-macos-new-window-creates-a-frame ()
  (let (created)
    (cl-letf (((symbol-function 'make-frame-command)
               (lambda () (setq created t))))
      (glassmacs-new-window)
      (should created))))

(ert-deftest glassmacs-macos-new-window-does-not-change-quit-binding ()
  (let ((global-map (copy-keymap global-map)))
    (define-key global-map [?\s-q] #'save-buffers-kill-emacs)
    (define-key global-map [ns-power-off] #'save-buffers-kill-emacs)
    (glassmacs--install-reopen-event-handler)
    (should (eq (lookup-key global-map [?\s-q])
                #'save-buffers-kill-emacs))
    (should (eq (lookup-key global-map [ns-power-off])
                #'save-buffers-kill-emacs))))

(ert-deftest glassmacs-native-jit-is-disabled-by-default-before-packages ()
  (should (boundp 'native-comp-jit-compilation))
  (should-not native-comp-jit-compilation)
  (should (boundp 'native-comp-enable-subr-trampolines))
  (should-not native-comp-enable-subr-trampolines)
  (should package--initialized)
  (let* ((native-comp-eln-load-path '("/user/cache/eln-cache/"))
         (bundle (make-temp-file "glassmacs-native-bundle-" t))
         (contents (expand-file-name "Contents/" bundle))
         (data-directory (expand-file-name "Resources/etc/" contents))
         (native-lisp (expand-file-name "Frameworks/native-lisp/" contents)))
    (unwind-protect
        (progn
          (make-directory data-directory t)
          (make-directory native-lisp t)
          (write-region "" nil (expand-file-name "Info.plist" contents))
          (let ((system-type 'darwin))
            (glassmacs--configure-native-compilation)
            (should (equal native-comp-eln-load-path
                           (list (file-name-as-directory
                                  (file-truename native-lisp))))))
          (let ((system-type 'gnu/linux))
            (glassmacs--configure-native-compilation)
            (should-not native-comp-eln-load-path)))
      (delete-directory bundle t))))

(ert-deftest glassmacs-native-compilation-does-not-use-user-cache ()
  (should-not native-comp-enable-subr-trampolines)
  (should-not
   (member (expand-file-name "eln-cache/" user-emacs-directory)
           native-comp-eln-load-path)))

(ert-deftest glassmacs-emacs-31-when-let-star-is-supported ()
  (should (equal (when-let* ((first 1)
                             (second (1+ first)))
                   (list first second))
                 '(1 2))))

(ert-deftest glassmacs-ordinary-elisp-and-bytecode-remain-loadable ()
  (let* ((directory (make-temp-file "glassmacs-lisp-package-" t))
         (source (expand-file-name "glassmacs-test-package.el" directory))
         (load-path (cons directory load-path)))
    (unwind-protect
        (progn
          (with-temp-file source
            (insert "(defun glassmacs-test-package-value () 'loaded)\n"
                    "(provide 'glassmacs-test-package)\n"))
          (should (byte-compile-file source))
          (require 'glassmacs-test-package)
          (should (eq (glassmacs-test-package-value) 'loaded))
          (unload-feature 'glassmacs-test-package t)
          (delete-file source)
          (require 'glassmacs-test-package)
          (should (eq (glassmacs-test-package-value) 'loaded)))
      (when (featurep 'glassmacs-test-package)
        (unload-feature 'glassmacs-test-package t))
      (delete-directory directory t))))

(ert-deftest glassmacs-document-classification-excludes-special-buffers ()
  (let ((document (generate-new-buffer "glassmacs-document"))
        (untitled (generate-new-buffer "Untitled"))
        (internal (generate-new-buffer "*Completions*"))
        (help (generate-new-buffer "glassmacs-help"))
        (r-process (generate-new-buffer "Glassmacs R session")))
    (unwind-protect
        (progn
          (with-current-buffer document
            (setq buffer-file-name "/tmp/analysis.R")
            (fundamental-mode))
          (with-current-buffer untitled
            (fundamental-mode))
          (with-current-buffer internal
            (fundamental-mode))
          (with-current-buffer help
            (help-mode))
          (with-current-buffer r-process
            (comint-mode))
          (should (glassmacs--ordinary-document-buffer-p document))
          (should (glassmacs--ordinary-document-buffer-p untitled))
          (should-not (glassmacs--ordinary-document-buffer-p internal))
          (should-not (glassmacs--ordinary-document-buffer-p help))
          (should-not (glassmacs--ordinary-document-buffer-p r-process)))
      (mapc (lambda (buffer)
              (when (buffer-live-p buffer) (kill-buffer buffer)))
            (list document untitled internal help r-process)))))

(ert-deftest glassmacs-document-policy-requires-graphical-ordinary-buffer ()
  (let ((document (generate-new-buffer "glassmacs-policy-document"))
        (special (generate-new-buffer "*Glassmacs Special*"))
        (policies '(new-frame new-tab reuse-current)))
    (unwind-protect
        (progn
          (with-current-buffer document
            (setq buffer-file-name "/tmp/analysis.R")
            (fundamental-mode))
          (with-current-buffer special
            (special-mode))
          (dolist (policy policies)
            (let ((glassmacs-document-opening-policy policy))
              (cl-letf (((symbol-function 'display-graphic-p)
                         (lambda (&optional _frame) t)))
                (should (eq (glassmacs--document-opening-action document)
                            policy))
                (should-not (glassmacs--document-opening-action special)))
              (cl-letf (((symbol-function 'display-graphic-p)
                         (lambda (&optional _frame) nil)))
                (should-not (glassmacs--document-opening-action document)))))
          (cl-letf (((symbol-function 'display-graphic-p)
                     (lambda (&optional _frame) nil)))
            (should-not (glassmacs--document-opening-action document))))
      (mapc (lambda (buffer)
              (when (buffer-live-p buffer) (kill-buffer buffer)))
            (list document special)))))

(ert-deftest glassmacs-document-opening-policy-is-persisted ()
  (let ((policies '(new-frame new-tab reuse-current))
         (original-default
          (default-value 'glassmacs-document-opening-policy)))
    (unwind-protect
        (dolist (policy policies)
          (let ((custom-file (make-temp-file "glassmacs-custom-")))
            (unwind-protect
                (progn
                  (delete-file custom-file)
                  (glassmacs-set-document-opening-policy policy)
                  (should (eq glassmacs-document-opening-policy policy))
                  (should (file-readable-p custom-file))
                  (set-default 'glassmacs-document-opening-policy
                               original-default)
                  (load custom-file nil t)
                  (should (eq glassmacs-document-opening-policy policy)))
              (when (file-exists-p custom-file)
                (delete-file custom-file)))))
      (set-default 'glassmacs-document-opening-policy original-default))))

(ert-deftest glassmacs-document-opening-command-works-graphically-and-in-terminal ()
  (let* ((custom-file (make-temp-file "glassmacs-custom-"))
         (policies '(new-frame new-tab reuse-current))
         (original-default
          (default-value 'glassmacs-document-opening-policy)))
    (unwind-protect
        (dolist (graphical '(nil t))
          (dolist (policy policies)
            (cl-letf (((symbol-function 'display-graphic-p)
                       (lambda (&optional _frame) graphical))
                      ((symbol-function 'completing-read)
                       (lambda (&rest _) (symbol-name policy))))
              (call-interactively #'glassmacs-set-document-opening-policy))
            (should (eq glassmacs-document-opening-policy policy))))
      (set-default 'glassmacs-document-opening-policy original-default)
      (when (file-exists-p custom-file)
        (delete-file custom-file)))))

(ert-deftest glassmacs-document-opening-policy-rejects-unknown-values ()
  (should-error (glassmacs-set-document-opening-policy 'unknown)
                :type 'user-error))

(ert-deftest glassmacs-file-menu-uses-document-opening-command ()
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin))
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _frame) t)))
      (glassmacs--install-document-menu))
    (should (eq (lookup-key global-map [menu-bar file open-file])
                'glassmacs-open-file))
    (should (eq (lookup-key global-map [menu-bar file new-document])
                'glassmacs-new-document))
    (should-not (lookup-key global-map [menu-bar file new-file]))))

(ert-deftest glassmacs-macos-menus-install-without-duplicating-cocoa-items ()
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin)
        (native-quit (lookup-key global-map [ns-power-off])))
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _frame) t)))
      (glassmacs--install-macos-menus)
      (glassmacs--install-macos-menus))
    (let ((menu (lookup-key global-map [menu-bar glassmacs]))
          (file-menu (lookup-key global-map [menu-bar file]))
          (window-menu (lookup-key global-map [menu-bar window]))
          (count 0))
      (map-keymap (lambda (event binding)
                    (when (and (eq event 'glassmacs-new-window) binding)
                      (setq count (1+ count))))
                  file-menu)
      (should (= count 0))
      (setq count 0)
      (map-keymap (lambda (event _binding)
                    (when (eq event 'glassmacs-new-window)
                      (setq count (1+ count))))
                  window-menu)
      (should (= count 1))
      (should-not (lookup-key menu [about]))
      (should-not (lookup-key menu [preferences]))
      (should (eq (lookup-key menu [keyboard-profile hybrid])
                  'glassmacs-select-hybrid-keyboard-profile))
      (should (eq (lookup-key menu [keyboard-profile traditional])
                  'glassmacs-select-traditional-keyboard-profile))
      (should (eq (lookup-key global-map [ns-power-off]) native-quit)))))

(ert-deftest glassmacs-native-preferences-menu-opens-glassmacs-settings ()
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin))
    (glassmacs--install-native-preferences-command)
    (should (eq (lookup-key global-map [ns-show-prefs])
                'glassmacs-open-preferences))))

(ert-deftest glassmacs-new-document-uses-each-configured-policy ()
  (let ((policies '(new-frame new-tab reuse-current))
        displayed)
    (unwind-protect
        (dolist (policy policies)
          (let ((glassmacs-document-opening-policy policy))
            (cl-letf (((symbol-function 'display-graphic-p)
                       (lambda (&optional _frame) t))
                      ((symbol-function 'called-interactively-p)
                       (lambda (&rest _) t))
                      ((symbol-function 'glassmacs--show-document-buffer)
                       (lambda (_buffer action)
                         (push action displayed))))
              (let ((buffer (call-interactively #'glassmacs-new-document)))
                (should (buffer-live-p buffer))
                (kill-buffer buffer)))))
      (should (equal (nreverse displayed) policies)))))

(ert-deftest glassmacs-cocoa-file-open-event-uses-document-policy ()
  (let* ((file (make-temp-file "glassmacs macOS ñ " nil ".R"))
         (ns-input-file (list file))
         (command-line-default-directory temporary-file-directory)
         (glassmacs-document-opening-policy 'new-tab)
         (shown nil))
    (unwind-protect
        (cl-letf (((symbol-function 'display-graphic-p)
                   (lambda (&optional _) t))
                  ((symbol-function 'ns-hide-emacs)
                   (lambda (&rest _) nil))
                  ((symbol-function 'glassmacs--show-document-buffer)
                   (lambda (buffer action)
                     (push (cons buffer action) shown))))
          (let ((buffer
                 (glassmacs--ns-find-file
                  (lambda (&rest _) (ert-fail "Cocoa file event was not intercepted")))))
            (unwind-protect
                (progn
                  (should (buffer-live-p buffer))
                  (should (equal (buffer-file-name buffer) (file-truename file))))
              ;; Do not leave a buffer visiting the deleted file behind.
              (kill-buffer buffer)))
          (should (= 1 (length shown)))
          (should (eq (cdar shown) 'new-tab))
          (should-not ns-input-file))
      (delete-file file))))

(ert-deftest glassmacs-visible-document-is-not-opened-in-an-extra-frame ()
  (let ((buffer (generate-new-buffer "glassmacs-visible-document"))
        (old-buffer (window-buffer (selected-window)))
        frame-created)
    (unwind-protect
        (progn
          (set-window-buffer (selected-window) buffer)
          (cl-letf (((symbol-function 'select-frame-set-input-focus)
                     (lambda (&rest _) nil))
                    ((symbol-function 'make-frame)
                     (lambda (&rest _)
                       (setq frame-created t)
                       (error "A visible document must be reused"))))
            (glassmacs--show-document-buffer buffer 'new-frame))
          (should-not frame-created)
          (should (eq (window-buffer (selected-window)) buffer))
          (should (eq (selected-window)
                      (get-buffer-window buffer t))))
      (set-window-buffer (selected-window) old-buffer)
      (when (buffer-live-p buffer)
        (kill-buffer buffer)))))

(ert-deftest glassmacs-new-document-programmatic-call-does-not-create-frame ()
  (let ((glassmacs-document-opening-policy 'new-frame)
        (displayed nil))
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _frame) t))
              ((symbol-function 'called-interactively-p)
               (lambda (&rest _) nil))
              ((symbol-function 'glassmacs--show-document-buffer)
               (lambda (&rest _) (setq displayed t))))
      (let ((buffer (glassmacs-new-document)))
        (should (buffer-live-p buffer))
        (should-not displayed)
        (kill-buffer buffer)))))

(ert-deftest glassmacs-open-file-policy-preserves-noninteractive-opens ()
  (let (called)
    (cl-letf (((symbol-function 'find-file)
               (lambda (filename &optional _wildcards)
                 (setq called filename)
                 'original-result)))
      (should
       (eq (glassmacs-open-file "/tmp/startup.R")
           'original-result))
      (should (equal called "/tmp/startup.R")))))

(ert-deftest glassmacs-diagnostics-report-local-capabilities-only ()
  (let ((glassmacs-home "/private/glassmacs")
        (buffer nil))
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _frame) nil))
              ((symbol-function 'locate-library)
               (lambda (_library &optional _path _nosuffix) nil))
              ((symbol-function 'executable-find)
               (lambda (_program) nil))
              ((symbol-function 'call-process)
               (lambda (&rest _) (ert-fail "Diagnostics must not run processes"))))
      (glassmacs-diagnostics)
      (setq buffer (get-buffer "*Glassmacs Diagnostics*"))
      (with-current-buffer buffer
        (goto-char (point-min))
        (should (search-forward "Emacs:" nil t))
        (should (search-forward "Operating system:" nil t))
        (should (search-forward "/private/glassmacs" nil t))
        (should (search-forward "ESS: not found" nil t))
        (should (search-forward "R: not found" nil t))
        (should-not (search-forward "SSH_AUTH_SOCK" nil t)))
      (kill-buffer buffer))))

(defvar glassmacs-test--menu-mode-map (make-sparse-keymap))
(define-minor-mode glassmacs-test--menu-mode
  "Minor mode with deliberately broken menu items."
  :keymap glassmacs-test--menu-mode-map)
(easy-menu-define glassmacs-test--broken-menu glassmacs-test--menu-mode-map
  "Broken test menu."
  '("Broken"
    ["Bad enable" ignore :enable (car 1)]
    ["Missing command" glassmacs-test--no-such-command]
    ["Disabled missing command" glassmacs-test--no-such-command-2 :enable nil]
    ("Hidden" :visible nil ["Broken but hidden" ignore :enable (car 1)])
    ["Fine" ignore]))
(define-key glassmacs-test--menu-mode-map [menu-bar broken filtered]
  '(menu-item "Filtered" ignore :filter (lambda (_) (error "Filter broke"))))

(ert-deftest glassmacs-menu-check-reports-broken-items ()
  "Menu forms that signal errors, failing filters and missing commands are
reported (Aquamacs #180, #256: menus that crashed in some modes)."
  (with-temp-buffer
    (glassmacs-test--menu-mode 1)
    (let ((problems (glassmacs-diagnostics-menu-problems)))
      (should (cl-some (lambda (p) (string-match-p "Bad enable: :enable signals" p)) problems))
      (should (cl-some (lambda (p) (string-match-p "glassmacs-test--no-such-command does not exist" p))
                       problems))
      (should (cl-some (lambda (p) (string-match-p "Filtered: :filter signals Filter broke" p))
                       problems))
      (should-not (cl-some (lambda (p) (string-match-p "Fine\\|Disabled\\|hidden" p))
                           problems)))))

(defun glassmacs-test--menu-problems-in-file (name contents)
  "Return the menu problems for a visited file NAME holding CONTENTS."
  (let* ((directory (make-temp-file "glassmacs-menus-" t))
         (file (expand-file-name name directory))
         (glassmacs-offer-package-installation nil))
    (write-region contents nil file)
    (let ((buffer (find-file-noselect file)))
      (unwind-protect
          (with-current-buffer buffer
            (list major-mode (glassmacs-diagnostics-menu-problems)))
        (kill-buffer buffer)
        (delete-directory directory t)))))

(ert-deftest glassmacs-macos-menu-buttons-evaluate-and-show-state ()
  "The Glassmacs menu's radio and toggle items evaluate, so macOS shows
their check marks.  :button takes (TYPE . FORM); writing (TYPE FORM)
makes Emacs evaluate ((eq ...)), which fails, so no mark ever showed.
These menus exist only in graphical macOS sessions, which batch tests
otherwise never build."
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin)
        (glassmacs-document-opening-policy 'new-tab))
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t)))
      (glassmacs--install-macos-menus)
      (with-temp-buffer
        ;; Only the Glassmacs menu: with graphics faked, this terminal
        ;; Emacs shows upstream GUI-only items it cannot evaluate.
        (should-not (cl-remove-if-not (lambda (problem)
                                        (string-match-p "> glassmacs >" problem))
                                      (glassmacs-diagnostics-menu-problems))))
      (let* ((menu (lookup-key global-map [menu-bar glassmacs document-opening]))
             (button (lambda (key)
                       ;; The raw (menu-item NAME COMMAND . PROPERTIES) binding.
                       (plist-get (nthcdr 3 (cdr (assq key menu))) :button))))
        (should (eq (car (funcall button 'new-tab)) :radio))
        (should (eval (cdr (funcall button 'new-tab)) t))
        (should-not (eval (cdr (funcall button 'new-frame)) t))))))

(ert-deftest glassmacs-menus-evaluate-cleanly-in-key-modes ()
  "Every menu item evaluates in the modes Glassmacs users work in."
  (dolist (document '(("notes.txt" "Prose.\n")
                      ("analysis.R" "x <- 1\n")
                      ("report.Rmd" "Prose.\n\n```{r}\nx <- 1\n```\n")
                      ("slides.qmd" "Prose.\n\n```{r}\nx <- 1\n```\n")
                      ("paper.Rnw" "\\documentclass{article}\n<<a>>=\nx <- 1\n@\n")
                      ("paper.tex" "\\documentclass{article}\n")
                      ("init.el" "(setq x 1)\n")))
    (pcase-let ((`(,mode ,problems) (apply #'glassmacs-test--menu-problems-in-file document)))
      (should (equal (list (car document) mode nil)
                     (list (car document) mode problems)))))
  (dolist (buffer (list (get-buffer-create "*scratch*")
                        (dired-noselect temporary-file-directory)
                        (with-current-buffer (get-buffer-create " *glassmacs-comint*")
                          (comint-mode)
                          (current-buffer))))
    (should (equal (list (buffer-name buffer) nil)
                   (list (buffer-name buffer)
                         (glassmacs-diagnostics-menu-problems buffer))))))

(ert-deftest glassmacs-self-check-passes-and-has-no-side-effects ()
  (cl-letf (((symbol-function 'call-process)
             (lambda (&rest _) (ert-fail "Self-check must not run programs")))
            ((symbol-function 'make-process)
             (lambda (&rest _) (ert-fail "Self-check must not run programs")))
            ((symbol-function 'gui-set-selection)
             (lambda (&rest _) (ert-fail "Self-check must not touch the clipboard")))
            ((symbol-function 'display-buffer) #'ignore))
    (let ((results (let ((native-comp-eln-load-path nil))
                     (with-temp-buffer (text-mode) (glassmacs-self-check)))))
      (should (>= (length results) 6))
      (should-not (cl-remove-if-not (lambda (result) (eq (nth 1 result) 'fail)) results))
      (with-current-buffer "*Glassmacs Self-Check*"
        (should (string-match-p "PASS +Literal text entry" (buffer-string))))
      (kill-buffer "*Glassmacs Self-Check*"))))

(ert-deftest glassmacs-interactive-find-file-uses-configured-policy ()
  (let* ((file (make-temp-file "glassmacs-open-policy-"))
         (opened-buffer nil)
         (selected-action nil)
         (glassmacs-document-opening-policy 'reuse-current))
    (unwind-protect
        (progn
          (cl-letf (((symbol-function 'display-graphic-p)
                     (lambda (&optional _frame) t))
                    ((symbol-function 'find-file-read-args)
                     (lambda (&rest _) (list file nil)))
                    ((symbol-function 'called-interactively-p)
                     (lambda (&rest _) t))
                    ((symbol-function 'glassmacs--show-document-buffer)
                     (lambda (buffer action)
                       (setq opened-buffer buffer
                             selected-action action)
                       (switch-to-buffer buffer))))
            (call-interactively #'glassmacs-open-file))
          (should (buffer-live-p opened-buffer))
          (should (eq selected-action 'reuse-current)))
      (when (buffer-live-p opened-buffer)
        (kill-buffer opened-buffer))
      (delete-file file))))

(ert-deftest glassmacs-package-state-is-isolated ()
  (should (equal user-emacs-directory
                 (file-name-as-directory (expand-file-name glassmacs-home))))
  (should (equal package-user-dir
                 (expand-file-name "elpa" glassmacs-home))))

(ert-deftest glassmacs-startup-does-not-touch-ordinary-emacs-home ()
  (let* ((temporary-home (make-temp-file "glassmacs-startup-" t))
         (ordinary-home (expand-file-name "ordinary-home" temporary-home))
         (ordinary-emacs-directory (expand-file-name ".emacs.d" ordinary-home))
         (ordinary-config-directory (expand-file-name ".config" ordinary-home))
         (ordinary-init (expand-file-name "init.el" ordinary-emacs-directory))
         (ordinary-dotemacs (expand-file-name ".emacs" ordinary-home))
         (isolated-home (expand-file-name "glassmacs" temporary-home))
         (launcher (expand-file-name "scripts/glassmacs" glassmacs-root))
         (original-files nil)
         (output (generate-new-buffer " *glassmacs startup test*"))
         (status nil))
    (unwind-protect
        (progn
          (make-directory ordinary-emacs-directory t)
          (make-directory ordinary-config-directory t)
          (write-region "(error \"ordinary init must not load\")\n" nil
                        ordinary-init)
          (write-region "ordinary Emacs settings\n" nil ordinary-dotemacs)
          (setq original-files
                (directory-files-recursively ordinary-home "." t))
          (let* ((process-environment (copy-sequence process-environment))
                 (default-directory glassmacs-root)
                 (expression
                  (format
                   (concat
                    "(progn"
                    " (unless (equal user-emacs-directory %S)"
                    "   (error \"unexpected user-emacs-directory: %s\""
                    "          user-emacs-directory))"
                    " (unless (equal package-user-dir %S)"
                    "   (error \"unexpected package-user-dir: %s\""
                    "          package-user-dir))"
                    " (unless (equal custom-file %S)"
                    "   (error \"unexpected custom-file: %s\" custom-file))"
                    " (when (and (boundp 'native-comp-jit-compilation)"
                    "            native-comp-jit-compilation)"
                    "   (error \"Glassmacs left native JIT enabled\"))"
                    " (when (and (boundp 'native-comp-enable-subr-trampolines)"
                    "            native-comp-enable-subr-trampolines)"
                    "   (error \"Glassmacs left trampoline generation enabled\"))"
                    " (when (and (boundp 'native-comp-eln-load-path)"
                    "            (member (expand-file-name \"eln-cache/\""
                    "                                     (expand-file-name \".emacs.d/\""
                    "                                                       (getenv \"HOME\")))"
                    "                    native-comp-eln-load-path))"
                    "   (error \"Glassmacs included the ordinary user .eln cache\")))")
                   (file-name-as-directory isolated-home)
                   (file-name-as-directory isolated-home)
                   (expand-file-name "elpa" isolated-home)
                   (expand-file-name "elpa" isolated-home)
                   (expand-file-name "custom.el" isolated-home)
                   (expand-file-name "custom.el" isolated-home))))
            (setenv "HOME" ordinary-home)
            (setenv "XDG_CONFIG_HOME" ordinary-config-directory)
            (setenv "GLASSMACS_HOME" isolated-home)
            (setq status
                  (call-process launcher nil output t
                                "--batch" "--eval" expression)))
          (unless (and (integerp status) (zerop status))
            (ert-fail
             (format "Glassmacs launcher failed (%s): %s"
                     status
                     (with-current-buffer output (buffer-string)))))
          (should (equal original-files
                         (directory-files-recursively ordinary-home "." t)))
          (with-temp-buffer
            (insert-file-contents ordinary-init)
            (should (equal (buffer-string)
                           "(error \"ordinary init must not load\")\n")))
          (with-temp-buffer
            (insert-file-contents ordinary-dotemacs)
            (should (equal (buffer-string) "ordinary Emacs settings\n")))
          (should-not (file-exists-p
                       (expand-file-name "elpa" ordinary-emacs-directory)))
          (should-not (file-exists-p
                       (expand-file-name "glassmacs" ordinary-config-directory))))
      (when (buffer-live-p output)
        (kill-buffer output))
      (delete-directory temporary-home t))))

(ert-deftest glassmacs-launcher-forwards-emacs-arguments ()
  (let* ((directory (make-temp-file "glassmacs-launcher-" t))
        (fake-emacs (expand-file-name "fake-emacs" directory))
        (arguments-file (expand-file-name "arguments" directory))
        (launcher (expand-file-name "scripts/glassmacs" glassmacs-root))
        (arguments '("-nw" "some file.R"
                     "/ssh:research:/home/user/project/analysis.R"
                     "--eval" "(message \"argument preserved\")"))
        (status nil))
    (unwind-protect
        (progn
         (with-temp-file fake-emacs
           (insert "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$GLASSMACS_TEST_ARGS\"\n"))
         (set-file-modes fake-emacs #o755)
         (let ((process-environment (copy-sequence process-environment)))
           (setenv "GLASSMACS_EMACS" fake-emacs)
           (setenv "GLASSMACS_TEST_ARGS" arguments-file)
           (setenv "GLASSMACS_HOME" (expand-file-name "home" directory))
           (setq status (apply #'call-process launcher nil nil nil arguments)))
         (should (zerop status))
         ;; The Glassmacs home is Emacs's user directory from the start, so
         ;; interactive startup does not create ~/.emacs.d.
         (should (file-directory-p (expand-file-name "home" directory)))
         (should
          (equal
           (with-temp-buffer
             (insert-file-contents arguments-file)
             (split-string (buffer-string) "\n" t))
           (append (list "-Q"
                         (concat "--init-directory=" (expand-file-name "home" directory))
                         "--load"
                         (expand-file-name "init.el" glassmacs-root))
                   arguments))))
      (delete-directory directory t))))

(ert-deftest glassmacs-launcher-reports-a-missing-emacs ()
  (let* ((directory (make-temp-file "glassmacs-launcher-missing-" t))
        (launcher (expand-file-name "scripts/glassmacs" glassmacs-root))
        (error-file (expand-file-name "stderr" directory))
        (output (generate-new-buffer " *glassmacs missing Emacs*"))
        (status nil))
    (unwind-protect
        (progn
         (let ((process-environment (copy-sequence process-environment)))
           (setenv "GLASSMACS_EMACS"
                   (expand-file-name "not-installed" directory))
           (setq status
                 (call-process launcher nil (list output error-file) nil)))
         (should (equal status 127))
         (with-temp-buffer
           (insert-file-contents error-file)
           (should (search-forward "GNU Emacs executable" nil t))
           (should (search-forward "GLASSMACS_EMACS" nil t))))
      (when (buffer-live-p output)
        (kill-buffer output))
      (delete-directory directory t))))

(ert-deftest glassmacs-plain-text-files-open-and-save-without-research-tools ()
  (let* ((directory (make-temp-file "glassmacs-plain-text-" t))
         (text-file (expand-file-name "notes.txt" directory))
         (extensionless-file (expand-file-name "NOTES" directory))
         buffers)
    (unwind-protect
        (cl-letf (((symbol-function 'executable-find)
                   (lambda (_program) nil))
                  ((symbol-function 'locate-library)
                   (lambda (_library &optional _path _nosuffix) nil)))
          (with-temp-file text-file
            (insert "plain text\n"))
          (with-temp-file extensionless-file
            (insert "extensionless text\n"))
          (push (find-file-noselect text-file) buffers)
          (push (find-file-noselect extensionless-file) buffers)
          (with-current-buffer (car (last buffers))
            (should (derived-mode-p 'text-mode))
            (goto-char (point-max))
            (insert "edited\n")
            (save-buffer))
          (with-current-buffer (car buffers)
            (should (eq major-mode 'fundamental-mode))
            (goto-char (point-max))
            (insert "edited\n")
            (save-buffer))
          (with-temp-buffer
            (insert-file-contents text-file)
            (should (equal (buffer-string) "plain text\nedited\n")))
          (with-temp-buffer
            (insert-file-contents extensionless-file)
            (should (equal (buffer-string) "extensionless text\nedited\n"))))
      (dolist (buffer buffers)
        (when (buffer-live-p buffer)
          (kill-buffer buffer)))
      (delete-directory directory t))))

(ert-deftest glassmacs-hybrid-bindings-are-defined ()
  (dolist (binding glassmacs-hybrid-keybindings)
    (should (commandp (cdr binding))))
  (should (eq (cdr (assoc [?\s-o] glassmacs-hybrid-keybindings))
              'glassmacs-open-file))
  (should (eq (cdr (assoc [?\s-S] glassmacs-hybrid-keybindings)) 'write-file))
  (should (eq (cdr (assoc [?\s-q] glassmacs-hybrid-keybindings))
              'glassmacs-recovery-quit)))

(ert-deftest glassmacs-does-not-rebind-emacs-prefix-keys ()
  (should (eq (lookup-key global-map (kbd "C-x")) 'Control-X-prefix))
  (should (eq (lookup-key global-map (kbd "C-c")) 'mode-specific-command-prefix))
  (should (eq (lookup-key global-map (kbd "M-x")) 'execute-extended-command)))

(ert-deftest glassmacs-installs-bindings-only-in-macos-graphical-frames ()
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin))
    (let ((glassmacs--saved-hybrid-keybindings nil))
      (cl-letf (((symbol-function 'display-graphic-p)
                 (lambda (&optional _frame) t)))
        (glassmacs--install-hybrid-bindings))
      (should (eq (lookup-key global-map [?\s-o]) 'glassmacs-open-file))))
  (let ((global-map (copy-keymap global-map))
        (system-type 'gnu/linux))
    (let ((glassmacs--saved-hybrid-keybindings nil))
      (cl-letf (((symbol-function 'display-graphic-p)
                 (lambda (&optional _frame) t)))
        (glassmacs--install-hybrid-bindings))
      (should-not (eq (lookup-key global-map [?\s-o]) 'glassmacs-open-file))))
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin))
    (let ((glassmacs--saved-hybrid-keybindings nil))
      (cl-letf (((symbol-function 'display-graphic-p)
                 (lambda (&optional _frame) nil)))
        (glassmacs--install-hybrid-bindings))
      (should-not (eq (lookup-key global-map [?\s-o]) 'glassmacs-open-file)))))

(ert-deftest glassmacs-hybrid-profile-can-be-disabled ()
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin)
        (glassmacs-keyboard-profile nil)
        (glassmacs--saved-hybrid-keybindings nil)
        (original (lookup-key global-map [?\s-o])))
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _frame) t)))
      (glassmacs--install-hybrid-bindings))
    (should (equal (lookup-key global-map [?\s-o]) original))))

(ert-deftest glassmacs-traditional-profile-restores-hybrid-overrides ()
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin)
        (glassmacs-keyboard-profile 'glassmacs-hybrid)
        (glassmacs--saved-hybrid-keybindings nil))
    (define-key global-map [?\s-o] #'find-file)
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _frame) t)))
      (glassmacs--install-hybrid-bindings)
      (should (eq (lookup-key global-map [?\s-o]) 'glassmacs-open-file))
      (setq glassmacs-keyboard-profile 'traditional-emacs)
      (glassmacs--install-hybrid-bindings)
      (should (eq (lookup-key global-map [?\s-o]) 'find-file))
      (setq glassmacs-keyboard-profile 'glassmacs-hybrid)
      (glassmacs--install-hybrid-bindings)
      (should (eq (lookup-key global-map [?\s-o]) 'glassmacs-open-file))
      (define-key global-map [?\s-o] #'find-file-literally)
      (setq glassmacs-keyboard-profile 'traditional-emacs)
      (glassmacs--install-hybrid-bindings)
      (should (eq (lookup-key global-map [?\s-o]) 'find-file-literally)))))

(ert-deftest glassmacs-hybrid-profile-follows-selected-frame-type ()
  (let* ((global-map (copy-keymap global-map))
         (system-type 'darwin)
         (glassmacs-keyboard-profile 'glassmacs-hybrid)
         (glassmacs--saved-hybrid-keybindings nil)
         (original (lookup-key global-map [?\s-o])))
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (frame) (eq frame 'graphical-frame))))
      (glassmacs--install-hybrid-bindings 'graphical-frame)
      (should (eq (lookup-key global-map [?\s-o]) 'glassmacs-open-file))
      (glassmacs--install-hybrid-bindings 'terminal-frame)
      (should (equal (lookup-key global-map [?\s-o]) original))
      (glassmacs--install-hybrid-bindings 'graphical-frame)
      (should (eq (lookup-key global-map [?\s-o]) 'glassmacs-open-file)))))

(ert-deftest glassmacs-keyboard-profile-is-persisted ()
  (let ((custom-file (make-temp-file "glassmacs-custom-"))
        (original-default (default-value 'glassmacs-keyboard-profile)))
    (unwind-protect
        (progn
          (delete-file custom-file)
          (glassmacs-set-keyboard-profile 'traditional-emacs)
          (should (eq (default-value 'glassmacs-keyboard-profile)
                      'traditional-emacs))
          (should (file-readable-p custom-file))
          (set-default 'glassmacs-keyboard-profile 'glassmacs-hybrid)
          (load custom-file nil t)
          (should (eq (default-value 'glassmacs-keyboard-profile)
                      'traditional-emacs)))
      (when (file-exists-p custom-file)
        (delete-file custom-file))
      (set-default 'glassmacs-keyboard-profile original-default))))

(ert-deftest glassmacs-keyboard-profile-write-failure-restores-previous-bindings ()
  "A failed preference write must not half-switch a live Cocoa keymap."
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin)
        (glassmacs-keyboard-profile 'glassmacs-hybrid)
        (glassmacs--saved-hybrid-keybindings nil)
        (original-default (default-value 'glassmacs-keyboard-profile)))
    (unwind-protect
        (cl-letf (((symbol-function 'display-graphic-p)
                   (lambda (&optional _frame) t))
                  ((symbol-function 'customize-save-variable)
                   (lambda (symbol value)
                     (set-default symbol value)
                     (error "simulated unavailable preference file"))))
          (glassmacs--install-hybrid-bindings)
          (should (eq (lookup-key global-map [?\s-n]) 'glassmacs-new-document))
          (should-error
           (glassmacs-set-keyboard-profile 'traditional-emacs)
           :type 'error)
          (should (eq (default-value 'glassmacs-keyboard-profile)
                      'glassmacs-hybrid))
          (should (eq (lookup-key global-map [?\s-n]) 'glassmacs-new-document)))
      (set-default 'glassmacs-keyboard-profile original-default))))

(ert-deftest glassmacs-keyboard-profile-change-uses-custom-setter ()
  "Successful Custom persistence must refresh the live keymap immediately."
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin)
        (glassmacs-keyboard-profile 'glassmacs-hybrid)
        (glassmacs--saved-hybrid-keybindings nil)
        (original-default (default-value 'glassmacs-keyboard-profile))
        (custom-file (make-temp-file "glassmacs-profile-")))
    (unwind-protect
        (cl-letf (((symbol-function 'display-graphic-p)
                   (lambda (&optional _frame) t)))
          (glassmacs--install-hybrid-bindings)
          (should (eq (lookup-key global-map [?\s-n]) 'glassmacs-new-document))
          (glassmacs-set-keyboard-profile 'traditional-emacs)
          (should (eq (default-value 'glassmacs-keyboard-profile)
                      'traditional-emacs))
          (should-not (eq (lookup-key global-map [?\s-n])
                          'glassmacs-new-document)))
      (set-default 'glassmacs-keyboard-profile original-default)
      (when (file-exists-p custom-file)
        (delete-file custom-file)))))

(ert-deftest glassmacs-file-associations-are-present ()
  (dolist (entry '(("\\.[Rr]\\'" . glassmacs-r-mode)
                   ("\\.Rmd\\'" . glassmacs-rmarkdown-mode)
                   ("\\.qmd\\'" . glassmacs-quarto-mode)
                   ("\\.\\(?:Rnw\\|Snw\\)\\'" . glassmacs-sweave-mode)
                   ("\\.Rd\\'" . glassmacs-rd-mode)))
    (should (member entry auto-mode-alist))))

(ert-deftest glassmacs-themes-load ()
  (glassmacs-load-theme 'dark)
  (should (memq 'glassmacs-dark custom-enabled-themes))
  (glassmacs-load-theme 'light)
  (should (memq 'glassmacs-light custom-enabled-themes)))

(ert-deftest glassmacs-optional-tools-fail-clearly ()
  (cl-letf (((symbol-function 'executable-find) (lambda (_program) nil)))
    (should-error (glassmacs-run-process "missing-tool" nil)
                  :type 'user-error))
  (cl-letf (((symbol-function 'locate-library) (lambda (_library) nil)))
    (should-error (glassmacs-r-start) :type 'user-error)))

(ert-deftest glassmacs-renderers-report-missing-executables ()
  (with-temp-buffer
    (setq buffer-file-name "/tmp/report with spaces.Rmd")
    (cl-letf (((symbol-function 'executable-find) (lambda (_program) nil)))
      (should-error (glassmacs-render-rmarkdown) :type 'user-error)
      (should-error (glassmacs-render-quarto) :type 'user-error)
      (should-error (glassmacs-knit-sweave) :type 'user-error))))

(ert-deftest glassmacs-shiny-reports-missing-rscript ()
  (let ((directory (make-temp-file "glassmacs-shiny-test-" t)))
    (unwind-protect
        (progn
          (write-region "" nil (expand-file-name "app.R" directory))
          (let ((default-directory directory))
            (cl-letf (((symbol-function 'executable-find)
                       (lambda (_program) nil)))
              (should-error (glassmacs-shiny-start) :type 'user-error))))
      (delete-directory directory t))))

(ert-deftest glassmacs-r-string-literals-escape-special-characters ()
  (should (equal (glassmacs-r-quote "a\\b\"c\n")
                 "\"a\\\\b\\\"c\\n\"")))

(ert-deftest glassmacs-rscript-evaluates-when-installed ()
  (unless (executable-find "Rscript")
    (ert-skip "Rscript is not installed"))
  (with-temp-buffer
    (should (zerop (process-file "Rscript" nil t nil "-e"
                                 "stopifnot(1 + 1 == 2)")))))

(ert-deftest glassmacs-rscript-renders-base-plot-to-png-when-available ()
  (unless (executable-find "Rscript")
    (ert-skip "Rscript is not installed"))
  (unless (zerop (process-file "Rscript" nil nil nil "-e"
                               "quit(status = !capabilities('png'))"))
    (ert-skip "R build has no PNG graphics capability"))
  (let ((image (make-temp-file "glassmacs-plot-" nil ".png")))
    (unwind-protect
        (let ((status
               (process-file
                "Rscript" nil nil nil "-e"
                (format "png(%s); plot(cars); dev.off()"
                        (glassmacs-r-quote image)))))
          (should (zerop status))
          (should (> (file-attribute-size (file-attributes image)) 0)))
      (when (file-exists-p image)
        (delete-file image)))))

(ert-deftest glassmacs-ess-mode-is-available-when-installed ()
  (unless (locate-library "ess-r-mode")
    (ert-skip "ESS is not installed"))
  (require 'ess-r-mode)
  (with-temp-buffer
    (ess-r-mode)
    (should (eq major-mode 'ess-r-mode))
    (should (eq (key-binding (kbd "C-c C-c"))
                'ess-eval-region-or-function-or-paragraph-and-step))
    (should (eq (key-binding (kbd "C-c C-r")) 'ess-eval-region))))

(ert-deftest glassmacs-ess-starts-r-and-evaluates-when-available ()
  (unless (and (locate-library "ess-site") (executable-find "R"))
    (ert-skip "ESS and R are required for the ESS integration test"))
  (require 'ess-site)
  (let ((ess-ask-for-ess-directory nil)
        (ess-ask-about-ess-directory nil)
        (buffer nil)
        process)
    (unwind-protect
        (progn
          (glassmacs-r-start)
          (setq buffer (get-buffer "*R*"))
          (unless buffer
            (setq buffer
                  (cl-find-if
                   (lambda (candidate)
                     (and (buffer-live-p candidate)
                          (get-buffer-process candidate)
                          (with-current-buffer candidate
                            (derived-mode-p 'inferior-ess-mode))))
                   (buffer-list))))
          (should buffer)
          (setq process (get-buffer-process buffer))
          (should (process-live-p process))
          (ess-wait-for-process process)
          (ess-send-string process "cat('GLASSMACS_ERT_OK')\n")
          (let ((deadline (+ (float-time) 15))
                found)
            (while (and (not found) (< (float-time) deadline))
              (accept-process-output process 0.1)
              (with-current-buffer buffer
                (setq found
                      (save-excursion
                        (goto-char (point-min))
                        (search-forward "GLASSMACS_ERT_OK" nil t)))))
            (should found)))
      (when (and (processp process) (process-live-p process))
        (set-process-query-on-exit-flag process nil)
        (delete-process process))
      (when (buffer-live-p buffer)
        (kill-buffer buffer)))))


(ert-deftest glassmacs-r-run-line-advances-r-source-after-send ()
  (with-temp-buffer
    (setq major-mode 'ess-r-mode)
    (insert "x <- 1\ny <- 2\n")
    (goto-char (point-min))
    (let ((calls 0)
          (glassmacs-r-queue-editor-submissions t))
      (cl-letf (((symbol-function 'glassmacs-r-resolve-source-target)
                 (lambda () 'mock-session))
               ((symbol-function 'glassmacs-queue-submit)
                 (lambda (source _session origin)
                   (should (equal source "x <- 1"))
                   (should (eq (plist-get origin :operation) 'line))
                   (cl-incf calls))))
        (glassmacs-r-send-line)
        (should (= calls 1))
        (should (= (line-number-at-pos) 2))))))

(ert-deftest glassmacs-r-run-line-does-not-advance-on-error ()
  (with-temp-buffer
    (setq major-mode 'ess-r-mode)
    (insert "stop('error')\ny <- 2\n")
    (goto-char (point-min))
    (let ((glassmacs-r-queue-editor-submissions t))
      (cl-letf (((symbol-function 'glassmacs-r-resolve-source-target)
                 (lambda () 'mock-session))
               ((symbol-function 'glassmacs-queue-submit)
                 (lambda (&rest _) (error "R submission failed"))))
        (should-error (glassmacs-r-send-line))
        (should (= (line-number-at-pos) 1))))))

(ert-deftest glassmacs-r-run-line-does-not-advance-non-r-buffer ()
  (with-temp-buffer
    (text-mode)
    (insert "one\ntwo\n")
    (goto-char (point-min))
    (let ((glassmacs-r-queue-editor-submissions t))
      (cl-letf (((symbol-function 'glassmacs-r-resolve-source-target)
                 (lambda () 'mock-session))
               ((symbol-function 'glassmacs-queue-submit)
                 (lambda (source &rest _)
                   (should (equal source "one"))
                   :queued)))
        (glassmacs-r-send-line)
        (should (= (line-number-at-pos) 1))))))

(ert-deftest glassmacs-new-buffer-mode-menu-has-selectable-commands ()
  (should (commandp (lookup-key glassmacs-new-buffer-mode-menu [text-mode])))
  (should (commandp (lookup-key glassmacs-new-buffer-mode-menu [other]))))

(ert-deftest glassmacs-new-buffer-mode-menu-creates-untitled-text-buffer ()
  (let ((command (lookup-key glassmacs-new-buffer-mode-menu [text-mode]))
        created)
    (save-window-excursion
      (unwind-protect
          (progn
            (funcall command)
            (setq created (current-buffer))
            (should (eq major-mode 'text-mode))
            (should-not buffer-file-name))
        (when (buffer-live-p created) (kill-buffer created))))))


(ert-deftest glassmacs-buffer-placement-replace-preserves-buffer ()
  (save-window-excursion
    (let ((source (generate-new-buffer " *glassmacs-move-source*"))
          (destination (generate-new-buffer " *glassmacs-move-destination*")))
      (unwind-protect
          (progn
            (switch-to-buffer destination)
            (let ((window (glassmacs-buffer-placement--display
                           source 'replace (selected-frame))))
              (should (eq (window-buffer window) source))
              (should (buffer-live-p destination))
              (should (buffer-live-p source))))
        (kill-buffer source)
        (kill-buffer destination)))))

(ert-deftest glassmacs-buffer-placement-split-preserves-original-view ()
  (save-window-excursion
    (delete-other-windows)
    (let ((source (generate-new-buffer " *glassmacs-split-source*")))
      (unwind-protect
          (let* ((original (selected-window))
                 (destination (glassmacs-buffer-placement--display
                               source 'split-right (selected-frame))))
            (should (window-live-p original))
            (should (window-live-p destination))
            (should-not (eq original destination))
            (should (eq (window-buffer destination) source)))
        (kill-buffer source)))))


(ert-deftest glassmacs-presentation-terminal-frame-policy-degrades-safely ()
  "Native-window preferences must not attempt to create terminal frames."
  (require 'glassmacs-presentation-model)
  (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) nil)))
    (should (eq (glassmacs-presentation-effective-placement 'new-frame)
                'reuse-current))
    (should (eq (glassmacs-presentation-effective-placement 'new-tab)
                'new-tab))))

(ert-deftest glassmacs-presentation-role-defaults-are-read-only ()
  (require 'glassmacs-presentation-model)
  (let ((glassmacs-document-opening-policy 'new-tab)
        (glassmacs-r-console-placement 'separate-window)
        (glassmacs-r-help-placement 'side-bottom)
        (glassmacs-preferences-opening-policy 'new-frame))
    (should (eq (glassmacs-presentation-role-default-placement 'document) 'new-tab))
    (should (eq (glassmacs-presentation-role-default-placement 'r-console) 'new-frame))
    (should (eq (glassmacs-presentation-role-default-placement 'r-help) 'split-below))
    (should (eq (glassmacs-presentation-role-default-placement 'preferences) 'new-frame))
    (should-not (glassmacs-presentation-role-default-placement 'utility))))

(ert-deftest glassmacs-presentation-bootstrap-respects-new-frame-policy ()
  "A native document open must not invoke the bootstrap replacement path."
  (let ((buffer (generate-new-buffer " *presentation-bootstrap-target*"))
        (source (current-buffer))
        (glassmacs-document-opening-policy 'new-frame)
        (bootstrap-called nil)
        (requested nil))
    (unwind-protect
        (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t))
                  ((symbol-function 'glassmacs-presentation-find-suitable-view)
                   (lambda (&rest _) nil))
                  ((symbol-function 'glassmacs--no-visible-graphical-frame-p)
                   (lambda () nil))
                  ((symbol-function 'glassmacs--ensure-visible-frame)
                   (lambda () (setq bootstrap-called t) t))
                  ((symbol-function 'glassmacs--document-opening-action)
                   (lambda (_) 'new-frame))
                  ((symbol-function 'make-frame)
                   (lambda (&rest _)
                     (setq requested 'new-frame)
                     (error "Native frame creation intercepted"))))
          (should-error (glassmacs-present-buffer buffer 'open))
          (should (eq requested 'new-frame))
          (should-not bootstrap-called)
          (should (eq (current-buffer) source)))
      (kill-buffer buffer))))

(provide 'test-glassmacs)
;;; test-glassmacs.el ends here

(defmacro glassmacs-test-with-profile (profile &rest body)
  "Run BODY with PROFILE installed on a copy of the global map."
  (declare (indent 1))
  `(let ((global-map (copy-keymap global-map))
         (system-type 'darwin)
         (glassmacs--saved-hybrid-keybindings nil)
         (glassmacs-keyboard-profile ,profile))
     (cl-letf (((symbol-function 'display-graphic-p)
                (lambda (&optional _frame) t)))
       (glassmacs--install-hybrid-bindings)
       ,@body)))

(ert-deftest glassmacs-command-n-is-new-document-in-hybrid-profile ()
  ;; Cocoa delivers Command-N as the integer event ?\s-n, not `super-n'.
  (glassmacs-test-with-profile 'glassmacs-hybrid
    (should (eq (lookup-key global-map [?\s-n]) 'glassmacs-new-document))))

(ert-deftest glassmacs-command-n-is-new-frame-in-traditional-profile ()
  (glassmacs-test-with-profile 'traditional-emacs
    (should-not (eq (lookup-key global-map [?\s-n]) 'glassmacs-new-document))))

(ert-deftest glassmacs-hybrid-bindings-use-cocoa-integer-events ()
  ;; Character chords must be integer events; Command with a function key
  ;; (s-up, s-backspace) is a symbol event carrying the super modifier.
  (dolist (binding glassmacs-hybrid-keybindings)
    (let ((event (aref (car binding) 0)))
      (should (memq 'super (event-modifiers event)))
      (should (or (integerp event)
                  (not (string-prefix-p "super-" (symbol-name event))))))))

(ert-deftest glassmacs-file-menu-dispatches-new-window-and-new-document ()
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin))
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _frame) t)))
      (require 'menu-bar)
      (glassmacs--install-document-menu)
      (glassmacs--install-macos-menus))
    (should (eq (lookup-key global-map [menu-bar file new-document])
                'glassmacs-new-document))
    (should-not (lookup-key global-map [menu-bar file glassmacs-new-window]))
    (should (eq (lookup-key global-map [menu-bar window glassmacs-new-window])
                'glassmacs-new-window))))

(ert-deftest glassmacs-new-document-creates-distinct-buffers ()
  (let (first second)
    (unwind-protect
        (progn
          (setq first (glassmacs-new-document)
                second (glassmacs-new-document))
          (should (buffer-live-p first))
          (should-not (eq first second))
          (should-not (eq first (get-buffer "*scratch*")))
          (should-not (buffer-file-name first)))
      (mapc #'kill-buffer (delq nil (list first second))))))

(ert-deftest glassmacs-new-window-restores-hidden-frame-without-new-frame ()
  (let ((system-type 'darwin)
        (glassmacs--hidden-final-frame 'hidden)
        shown created buffers-created visible)
    (cl-letf (((symbol-function 'frame-live-p) (lambda (f) (eq f 'hidden)))
              ((symbol-function 'frame-visible-p) (lambda (_f) (and visible t)))
              ((symbol-function 'make-frame-visible)
               (lambda (f) (setq shown f visible t)))
              ((symbol-function 'select-frame-set-input-focus) #'ignore)
              ((symbol-function 'generate-new-buffer)
               (lambda (&rest _) (setq buffers-created t)))
              ((symbol-function 'make-frame-command)
               (lambda () (setq created t))))
      (glassmacs-new-window)
      (should (eq shown 'hidden))
      (should-not created)
      (should-not buffers-created))))

(ert-deftest glassmacs-reopen-and-new-window-share-semantics ()
  (let ((system-type 'darwin) (glassmacs--hidden-final-frame nil) created)
    (cl-letf (((symbol-function 'make-frame-command)
               (lambda () (setq created t))))
      (glassmacs-reopen)
      (should created))))

;;; Windowless (no visible frame) command handling.  These are mock tests;
;;; real Cocoa event delivery is exercised by the physical-Mac procedure.

(defmacro glassmacs-test-windowless (&rest body)
  "Run BODY with one hidden retained frame `hid' and no visible frame."
  (declare (indent 0))
  `(let ((system-type 'darwin)
         (glassmacs--hidden-final-frame 'hid)
         (visible nil) made buffers-shown)
     (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t))
               ((symbol-function 'called-interactively-p) (lambda (&rest _) t))
               ((symbol-function 'frame-list) (lambda () '(hid)))
               ((symbol-function 'window-list)
                (glassmacs-test--mock-frame-window-list
                 (symbol-function 'window-list)))
               ((symbol-function 'frame-live-p) (lambda (f) (eq f 'hid)))
               ((symbol-function 'frame-parent) (lambda (_f) nil))
               ((symbol-function 'frame-visible-p) (lambda (_f) visible))
               ((symbol-function 'make-frame-visible)
                (lambda (_f) (setq visible t)))
               ((symbol-function 'select-frame-set-input-focus) #'ignore)
               ((symbol-function 'make-frame)
                (lambda (&rest _) (setq made t) 'new))
               ((symbol-function 'make-frame-command)
                (lambda () (setq made t)))
               ((symbol-function 'switch-to-buffer)
                (lambda (b &rest _) (push b buffers-shown))))
       ,@body)))

(ert-deftest glassmacs-windowless-detects-no-visible-frame ()
  (glassmacs-test-windowless
    (should (glassmacs--no-visible-graphical-frame-p))
    (setq visible t)
    (should-not (glassmacs--no-visible-graphical-frame-p))))

(ert-deftest glassmacs-windowless-new-document-reuses-hidden-frame-per-policy ()
  (dolist (policy '(new-frame new-tab reuse-current))
    (glassmacs-test-windowless
      (let ((glassmacs-document-opening-policy policy) buffer)
        (unwind-protect
            (progn
              (setq buffer (call-interactively #'glassmacs-new-document))
              (should visible)
              (should-not made)
              (should (equal buffers-shown (list buffer)))
              (should-not (eq buffer (get-buffer "*scratch*")))
              (should-not glassmacs--hidden-final-frame))
          (when (buffer-live-p buffer) (kill-buffer buffer)))))))

(ert-deftest glassmacs-windowless-open-file-shows-in-hidden-frame ()
  (glassmacs-test-windowless
    (let ((glassmacs-document-opening-policy 'new-frame)
          (buffer (generate-new-buffer "doc.txt")))
      (unwind-protect
          (progn
            (glassmacs--show-document-buffer buffer 'new-frame)
            (should visible)
            (should-not made)
            (should (equal buffers-shown (list buffer))))
        (kill-buffer buffer)))))

(ert-deftest glassmacs-visible-new-document-still-honors-new-frame-policy ()
  (let ((system-type 'darwin)
        (glassmacs--hidden-final-frame nil)
        (glassmacs-document-opening-policy 'new-frame)
        made buffer)
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t))
              ((symbol-function 'called-interactively-p) (lambda (&rest _) t))
              ((symbol-function 'frame-list) (lambda () '(vis)))
              ((symbol-function 'window-list)
               (glassmacs-test--mock-frame-window-list
                (symbol-function 'window-list)))
              ((symbol-function 'frame-live-p) (lambda (f) (eq f 'vis)))
              ((symbol-function 'frame-parent) (lambda (_f) nil))
              ((symbol-function 'frame-visible-p) (lambda (_f) t))
              ((symbol-function 'make-frame)
               (lambda (&rest _) (setq made t) (selected-frame)))
              ((symbol-function 'select-frame-set-input-focus) #'ignore))
      (unwind-protect
          (progn (setq buffer (call-interactively #'glassmacs-new-document))
                 (should made))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest glassmacs-windowless-buffer-command-reveals-frame ()
  (glassmacs-test-windowless
    (let ((glassmacs--command-started-windowless nil)
          (this-command 'switch-to-buffer))
      (glassmacs--note-windowless-command-start)
      (should glassmacs--command-started-windowless)
      (glassmacs--reveal-frame-after-windowless-command)
      (should visible)
      (should-not made))))

(ert-deftest glassmacs-windowless-quit-and-hide-do-not-reveal-frame ()
  (dolist (command '(save-buffers-kill-emacs kill-emacs delete-frame))
    (glassmacs-test-windowless
      (let ((glassmacs--command-started-windowless t)
            (this-command command))
        (glassmacs--reveal-frame-after-windowless-command)
        (should-not visible)))))

(ert-deftest glassmacs-command-started-visible-does-not-reveal-frame ()
  (glassmacs-test-windowless
    (setq visible t)
    (let ((glassmacs--command-started-windowless nil)
          (this-command 'switch-to-buffer))
      (glassmacs--reveal-frame-after-windowless-command)
      (should-not glassmacs--command-started-windowless))))

(ert-deftest glassmacs-windowless-dock-reopen-creates-no-buffers ()
  (glassmacs-test-windowless
    (let ((before (buffer-list)))
      (glassmacs-reopen)
      (should visible)
      (should-not made)
      (should (equal before (buffer-list))))))

(ert-deftest glassmacs-windowless-hooks-are-installed ()
  (glassmacs-test-with-installed-lifecycle
    (should (memq #'glassmacs--note-windowless-command-start
                  pre-command-hook))
    (should (memq #'glassmacs--reveal-frame-after-windowless-command
                  post-command-hook))))

(ert-deftest glassmacs-windowless-command-n-follows-keyboard-profile ()
  (glassmacs-test-with-profile 'glassmacs-hybrid
    (should (eq (lookup-key global-map [?\s-n]) 'glassmacs-new-document)))
  ;; Only Cocoa's ns-win.el binds Command-N to `make-frame'; emulate it.
  (let ((global-map (copy-keymap global-map)))
    (define-key global-map [?\s-n] 'make-frame)
    (glassmacs-test-with-profile 'traditional-emacs
      (should (eq (lookup-key global-map [?\s-n]) 'make-frame)))))

;; Small Aquamacs compatibility improvements.
(ert-deftest glassmacs-finder-reveal-rejects-nonfile-buffer ()
  (with-temp-buffer
    (should-error (glassmacs-reveal-in-finder) :type 'user-error)))

(ert-deftest glassmacs-finder-reveal-rejects-remote-path ()
  (with-temp-buffer
    (setq buffer-file-name "/ssh:example.invalid:/tmp/file.R")
    (should-error (glassmacs-reveal-in-finder) :type 'user-error)))

(ert-deftest glassmacs-finder-reveal-invokes-open-with-safe-arguments ()
  (let ((system-type 'darwin)
        (path (make-temp-file "glassmacs finder " nil ".R"))
        observed)
    (unwind-protect
        (with-temp-buffer
          (setq buffer-file-name path)
          (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
                    ((symbol-function 'executable-find) (lambda (_) "/usr/bin/open"))
                    ((symbol-function 'call-process)
                     (lambda (&rest args) (setq observed args) 0)))
            (glassmacs-reveal-in-finder)
            (should (equal observed (list "/usr/bin/open" nil nil nil "-R" path)))))
      (delete-file path))))

(ert-deftest glassmacs-finder-reveal-reports-command-failure ()
  (let ((system-type 'darwin)
        (path (make-temp-file "glassmacs finder " nil ".R")))
    (unwind-protect
        (with-temp-buffer
          (setq buffer-file-name path)
          (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
                    ((symbol-function 'executable-find) (lambda (_) "/usr/bin/open"))
                    ((symbol-function 'call-process) (lambda (&rest _) 1)))
            (should-error (glassmacs-reveal-in-finder) :type 'user-error)))
      (delete-file path))))

(ert-deftest glassmacs-opening-policy-menu-commands-are-installed ()
  (let ((system-type 'darwin)
        (global-map (copy-keymap global-map)))
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t)))
      (glassmacs--install-macos-menus)
      (dolist (entry '((new-frame . glassmacs-select-opening-new-frame)
                       (new-tab . glassmacs-select-opening-new-tab)
                       (reuse-current . glassmacs-select-opening-reuse-current)))
        (should (eq (lookup-key global-map
                                (vector 'menu-bar 'glassmacs 'document-opening
                                        (car entry)))
                    (cdr entry)))))))

(ert-deftest glassmacs-hybrid-profile-binds-redo ()
  (glassmacs-test-with-profile 'glassmacs-hybrid
    (should (eq (lookup-key global-map [?\s-Z]) 'undo-redo))))

(ert-deftest glassmacs-recent-files-rejects-unknown-path ()
  (let ((recentf-list '("/tmp/known.R")))
    (should-error (glassmacs-open-recent-file "/tmp/other.R")
                  :type 'user-error)))

(ert-deftest glassmacs-recent-files-rejects-missing-path ()
  (let ((recentf-list '("/glassmacs/nonexistent/file.R")))
    (should-error (glassmacs-open-recent-file (car recentf-list))
                  :type 'user-error)))

(ert-deftest glassmacs-recent-files-respects-document-policy ()
  (let* ((path (make-temp-file "glassmacs-recent-" nil ".R"))
         (recentf-list (list path))
         observed)
    (unwind-protect
        (cl-letf (((symbol-function 'glassmacs--open-file-with-policy)
                   (lambda (&rest args) (setq observed args))))
          (glassmacs-open-recent-file path)
          (should (equal observed (list path nil t))))
      (delete-file path))))

(ert-deftest glassmacs-clear-recent-files-requires-confirmation ()
  (let ((recentf-list '("/tmp/a.R")) saved)
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (_) nil))
              ((symbol-function 'recentf-save-list)
               (lambda () (setq saved t))))
      (glassmacs-clear-recent-files)
      (should (equal recentf-list '("/tmp/a.R")))
      (should-not saved))
    (cl-letf (((symbol-function 'yes-or-no-p) (lambda (_) t))
              ((symbol-function 'recentf-save-list)
               (lambda () (setq saved t))))
      (glassmacs-clear-recent-files)
      (should-not recentf-list)
      (should saved))))

(ert-deftest glassmacs-print-document-dispatches-available-backend ()
  (with-temp-buffer
    (let (printed)
      (cl-letf (((symbol-function 'ns-print-buffer)
                 (lambda () (interactive) (setq printed 'native))))
        (glassmacs-print-document)
        (should (eq printed 'native))))))

(ert-deftest glassmacs-macos-native-bridge-failure-warns-instead-of-aborting ()
  (let ((system-type 'darwin)
        (glassmacs-root "/Applications/Glassmacs.app/Contents/Resources/Glassmacs")
        warnings)
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _frame) t))
              ((symbol-function 'file-readable-p) (lambda (_path) t))
              ((symbol-function 'module-load)
               (lambda (_path) (error "Module could not be initialized")))
              ((symbol-function 'display-warning)
               (lambda (_type message &rest _) (push message warnings))))
      (should-not (glassmacs--load-native-reopen-bridge))
      (should (string-match-p "failed to load" (car warnings))))))

(ert-deftest glassmacs-native-compilation-keeps-read-only-system-directories ()
  (let ((native-comp-eln-load-path '("/home/user/.emacs.d/eln-cache/"
                                     "/usr/lib/emacs/native-lisp/"
                                     "/missing/native-lisp/"))
        (data-directory "/usr/share/emacs/etc/")
        (system-type 'gnu/linux))
    (cl-letf (((symbol-function 'file-directory-p)
               (lambda (directory) (not (string-prefix-p "/missing" directory))))
              ((symbol-function 'file-writable-p)
               (lambda (directory) (string-prefix-p "/home/" directory))))
      (glassmacs--configure-native-compilation)
      (should (equal native-comp-eln-load-path
                     '("/usr/lib/emacs/native-lisp/"))))))

(ert-deftest glassmacs-empty-home-variable-means-the-default-home ()
  "Like the macOS launcher, an empty GLASSMACS_HOME is unset, so state is
not written into the directory Emacs started in."
  (let ((process-environment (cons "GLASSMACS_HOME=" process-environment))
        (default-directory "/tmp/project/"))
    (should (equal (glassmacs--default-home)
                   (file-name-as-directory (expand-file-name "~/.config/glassmacs")))))
  (let ((process-environment (cons "GLASSMACS_HOME=/tmp/glassmacs-home" process-environment)))
    (should (equal (glassmacs--default-home) "/tmp/glassmacs-home/"))))

(ert-deftest glassmacs-preference-toggles-are-saved-in-glassmacs-home ()
  "Glassmacs starts with -Q; its preference commands must still save.
Emacs refuses to save customizations when it thinks no init file was
read, so without Glassmacs recording its init.el, toggles changed only
the session."
  (should (equal user-init-file (expand-file-name "init.el" glassmacs-root)))
  (should (equal (custom-file t) custom-file))
  (let* ((home (file-name-as-directory (make-temp-file "glassmacs-toggles-" t)))
         (custom-file (expand-file-name "custom.el" home))
         (original glassmacs-right-option-types-characters))
    (unwind-protect
        (progn
          (glassmacs-toggle-right-option-types-characters)
          (should (string-match-p "glassmacs-right-option-types-characters"
                                  (with-temp-buffer
                                    (insert-file-contents custom-file)
                                    (buffer-string)))))
      (customize-set-variable 'glassmacs-right-option-types-characters original)
      (put 'glassmacs-right-option-types-characters 'saved-value nil)
      (delete-directory home t))))

(ert-deftest glassmacs-safe-local-variables-are-saved-in-glassmacs-home ()
  "Answering \"!\" to a file's local variables saves them in the Glassmacs
custom file, so the choice survives relaunch without touching ~/.emacs.d
(Aquamacs #251)."
  (let* ((home (file-name-as-directory (make-temp-file "glassmacs-safe-locals-" t)))
         (custom-file (expand-file-name "custom.el" home))
         (safe-local-variable-values nil))
    (unwind-protect
        (progn
          (customize-push-and-save 'safe-local-variable-values '((fill-column . 72)))
          (should (file-readable-p custom-file))
          (should (string-match-p "(fill-column \\. 72)"
                                  (with-temp-buffer
                                    (insert-file-contents custom-file)
                                    (buffer-string)))))
      (put 'safe-local-variable-values 'saved-value nil)
      (delete-directory home t))))

(ert-deftest glassmacs-files-round-trip-encodings-and-line-endings ()
  "Opening and saving a file after an edit keeps its encoding, byte-order
mark and line endings."
  (let ((directory (make-temp-file "glassmacs-encodings-" t))
        (glassmacs-offer-package-installation nil))
    (unwind-protect
        (dolist (case `(("utf8-bom.txt" ,(encode-coding-string "\ufeffré\n" 'utf-8))
                        ("latin1.txt" ,(encode-coding-string "café\n" 'latin-1))
                        ("crlf.R" "x <- 1\r\ny <- 2\r\n")
                        ("utf8.R" ,(encode-coding-string "# naïve ✓\nx <- 1\n" 'utf-8))))
          (let ((file (expand-file-name (car case) directory))
                (original (cadr case)))
            (let ((coding-system-for-write 'binary))
              (write-region original nil file))
            (with-current-buffer (find-file-noselect file)
              (goto-char (point-max))
              (insert "z")
              (delete-char -1)
              (set-buffer-modified-p t)
              (save-buffer)
              (kill-buffer))
            (should (equal (list (car case)
                                 (with-temp-buffer
                                   (set-buffer-multibyte nil)
                                   (let ((coding-system-for-read 'binary))
                                     (insert-file-contents file))
                                   (buffer-string)))
                           (list (car case) original)))))
      (delete-directory directory t))))

(ert-deftest glassmacs-home-is-created-when-missing ()
  (let* ((parent (make-temp-file "glassmacs-home-parent-" t))
         (glassmacs-home (file-name-as-directory
                          (expand-file-name "nested/home" parent))))
    (unwind-protect
        (progn
          (glassmacs--ensure-home)
          (should (file-directory-p glassmacs-home)))
      (delete-directory parent t))))

(defun glassmacs-test--wait-for-process (process)
  "Wait until PROCESS has exited and its sentinel has run.
Call this before the process can have exited, so the sentinel is seen.
A fixed short wait after exit is not enough: timers (auto-revert, for
example) can run first and delay the sentinel."
  (let ((sentinel-ran nil))
    (add-function :after (process-sentinel process)
                  (lambda (&rest _) (setq sentinel-ran t)))
    (with-timeout (10 (error "Process %s did not finish" process))
      (while (not sentinel-ran)
        (accept-process-output process 0.05)))))

(ert-deftest glassmacs-run-process-is-asynchronous-and-reports-status ()
  (let ((glassmacs--current-process nil)
        messages)
    (cl-letf (((symbol-function 'display-buffer) #'ignore)
              ((symbol-function 'message)
               (lambda (format-string &rest args)
                 (push (apply #'format format-string args) messages))))
      (let ((process (glassmacs-run-process "sh" '("-c" "sleep 0.2; echo rendered"))))
        (should (processp process))
        ;; The call returns while the program is still running.
        (should (process-live-p process))
        (should-error (glassmacs-run-process "sh" '("-c" "true"))
                      :type 'user-error)
        (glassmacs-test--wait-for-process process)
        (should (string-match-p "sh finished" (car messages)))
        (with-current-buffer glassmacs-process-buffer-name
          (should (string-match-p "rendered" (buffer-string)))))
      (let ((process (glassmacs-run-process "sh" '("-c" "exit 3"))))
        (glassmacs-test--wait-for-process process)
        (should (string-match-p "exit status 3" (car messages)))))))

(ert-deftest glassmacs-render-offers-to-save-modified-document ()
  (with-temp-buffer
    (setq buffer-file-name "/tmp/glassmacs-unsaved.qmd")
    (insert "edited")
    (let (saved rendered)
      (cl-letf (((symbol-function 'save-buffer)
                 (lambda (&rest _) (setq saved t) (set-buffer-modified-p nil)))
                ((symbol-function 'glassmacs-run-process)
                 (lambda (&rest _) (setq rendered t))))
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (_prompt) nil)))
          (should-error (glassmacs-render-quarto) :type 'user-error)
          (should-not saved)
          (should-not rendered))
        (cl-letf (((symbol-function 'y-or-n-p) (lambda (_prompt) t)))
          (glassmacs-render-quarto)
          (should saved)
          (should rendered))))
    (set-buffer-modified-p nil)))

(ert-deftest glassmacs-recovery-excludes-process-and-special-buffers ()
  (with-current-buffer (generate-new-buffer "recovery-eligibility-test")
    (unwind-protect
        (progn
          (text-mode)
    (should (glassmacs-recovery--eligible-p))
    (special-mode)
    (should-not (glassmacs-recovery--eligible-p))
    (fundamental-mode)
    (setq buffer-file-name "/ssh:host:/private.R")
          (should-not (glassmacs-recovery--eligible-p)))
      (kill-buffer (current-buffer)))))

(ert-deftest glassmacs-recovery-preserves-two-distinct-untitled-buffers ()
  (let* ((glassmacs-recovery-directory (make-temp-file "glassmacs-safe-" t))
         (first (generate-new-buffer "recovery-note"))
         (second (generate-new-buffer "recovery-note"))
         ids)
    (unwind-protect
        (progn
          (with-current-buffer first (insert "first unsaved note"))
          (with-current-buffer second (insert "second unsaved note"))
          (glassmacs-recovery--ensure-directory)
          (let ((one (glassmacs-recovery--snapshot first))
                (two (glassmacs-recovery--snapshot second)))
            (setq ids (list (plist-get one :id) (plist-get two :id)))
            (should-not (equal (car ids) (cadr ids)))
            (should (equal (with-temp-buffer
                             (insert-file-contents
                              (expand-file-name
                               (plist-get one :snapshot)
                               glassmacs-recovery-directory))
                             (buffer-string))
                           "first unsaved note"))
            (should (equal (with-temp-buffer
                             (insert-file-contents
                              (expand-file-name
                               (plist-get two :snapshot)
                               glassmacs-recovery-directory))
                             (buffer-string))
                           "second unsaved note"))))
      (kill-buffer first)
      (kill-buffer second)
      (delete-directory glassmacs-recovery-directory t))))

(ert-deftest glassmacs-recovery-failed-preserve-never-quits ()
  (let ((glassmacs-preserve-open-buffers-on-quit t)
        (quit-called nil))
    (cl-letf (((symbol-function 'glassmacs-recovery-preserve)
               (lambda () (error "Disk unavailable")))
              ((symbol-function 'save-buffers-kill-emacs)
               (lambda (&rest _) (setq quit-called t))))
      (glassmacs-recovery-quit)
      (should-not quit-called))))

(ert-deftest glassmacs-recovery-success-quit-avoids-save-prompts ()
  (let ((glassmacs-preserve-open-buffers-on-quit t)
        (preserved nil) (quit-called nil) (prompt-called nil))
    (cl-letf (((symbol-function 'glassmacs-recovery-preserve)
               (lambda () (setq preserved t)))
              ((symbol-function 'save-buffers-kill-emacs)
               (lambda (&rest _)
                 (setq quit-called t)
                 (save-some-buffers)))
              ((symbol-function 'save-some-buffers)
               (lambda (&rest _) (setq prompt-called t))))
      (glassmacs-recovery-quit)
      (should preserved)
      (should quit-called)
      (should-not prompt-called))))

(ert-deftest glassmacs-recovery-large-dirty-buffer-fails-closed ()
  (let ((glassmacs-recovery-directory (make-temp-file "glassmacs-budget-" t))
        (glassmacs-recovery-max-buffer-bytes 8)
        (glassmacs-recovery-max-total-bytes 10000)
        (buffer (generate-new-buffer "large-recovery-test")))
    (unwind-protect
        (progn
          (with-current-buffer buffer (insert "0123456789"))
          (should-error (glassmacs-recovery--snapshot buffer))
          (should (= (glassmacs-recovery--storage-bytes) 0)))
      (with-current-buffer buffer (set-buffer-modified-p nil))
      (kill-buffer buffer)
      (delete-directory glassmacs-recovery-directory t))))

(ert-deftest glassmacs-recovery-total-budget-blocks-snapshot ()
  (let ((glassmacs-recovery-directory (make-temp-file "glassmacs-budget-" t))
        (glassmacs-recovery-max-buffer-bytes 1000)
        (glassmacs-recovery-max-total-bytes 5)
        (buffer (generate-new-buffer "total-budget-test")))
    (unwind-protect
        (progn
          (with-current-buffer buffer (insert "more than five bytes"))
          (should-error (glassmacs-recovery--snapshot buffer))
          (should (= (glassmacs-recovery--storage-bytes) 0)))
      (with-current-buffer buffer (set-buffer-modified-p nil))
      (kill-buffer buffer)
      (delete-directory glassmacs-recovery-directory t))))

(ert-deftest glassmacs-recovery-reuses-unchanged-protected-snapshot ()
  (let* ((glassmacs-recovery-directory (make-temp-file "glassmacs-reuse-" t))
         (glassmacs-recovery-max-buffer-bytes 1000)
         (glassmacs-recovery-max-total-bytes 10000)
         (glassmacs-recovery--last-snapshots (make-hash-table :test 'equal))
         (buffer (generate-new-buffer "reuse-recovery-test")))
    (unwind-protect
        (progn
          (with-current-buffer buffer (insert "unchanged content"))
          (let* ((first (glassmacs-recovery--snapshot buffer))
                 (name (plist-get first :snapshot)))
            (glassmacs-recovery--write-private
             (glassmacs-recovery--manifest-path)
             (prin1-to-string (list :version 1 :buffers (list first))))
            (let ((second (glassmacs-recovery--snapshot buffer)))
              (should (equal name (plist-get second :snapshot)))
              (should (= (length (directory-files
                                  glassmacs-recovery-directory nil
                                  "\\.text\\'")) 1)))))
      (with-current-buffer buffer (set-buffer-modified-p nil))
      (kill-buffer buffer)
      (delete-directory glassmacs-recovery-directory t))))

(ert-deftest glassmacs-recovery-reclaim-preserves-indexed-snapshots ()
  (let ((glassmacs-recovery-directory (make-temp-file "glassmacs-gc-" t)))
    (unwind-protect
        (progn
          (glassmacs-recovery--write-private
           (expand-file-name "protected.text" glassmacs-recovery-directory)
           "protected")
          (glassmacs-recovery--write-private
           (expand-file-name "orphan.text" glassmacs-recovery-directory)
           "orphan")
          (glassmacs-recovery--write-private
           (glassmacs-recovery--manifest-path)
           (prin1-to-string
            '(:version 1 :buffers ((:snapshot "protected.text")))))
          (should (= (glassmacs-recovery-reclaim) 6))
          (should (file-exists-p
                   (expand-file-name "protected.text"
                                     glassmacs-recovery-directory)))
          (should-not (file-exists-p
                       (expand-file-name "orphan.text"
                                         glassmacs-recovery-directory))))
      (delete-directory glassmacs-recovery-directory t))))

(ert-deftest glassmacs-recovery-corrupt-index-blocks-reclamation ()
  (let ((glassmacs-recovery-directory (make-temp-file "glassmacs-gc-" t)))
    (unwind-protect
        (progn
          (glassmacs-recovery--write-private
           (glassmacs-recovery--manifest-path) "not-a-manifest")
          (glassmacs-recovery--write-private
           (expand-file-name "unknown.text" glassmacs-recovery-directory)
           "keep")
          (should-error (glassmacs-recovery-reclaim))
          (should (file-exists-p
                   (expand-file-name "unknown.text"
                                     glassmacs-recovery-directory))))
      (delete-directory glassmacs-recovery-directory t))))

(ert-deftest glassmacs-recovery-transaction-blocks-reclamation ()
  (let ((glassmacs-recovery-directory (make-temp-file "glassmacs-journal-" t)))
    (unwind-protect
        (progn
          (glassmacs-recovery--write-private
           (expand-file-name "orphan.text" glassmacs-recovery-directory)
           "unsaved")
          (glassmacs-recovery--write-private
           (glassmacs-recovery--transaction-path)
           "interrupted")
          (should-error (glassmacs-recovery-reclaim))
          (should-error
           (glassmacs-recovery--write-index-transaction "crash.eldata" nil))
          (should (file-exists-p
                   (expand-file-name "orphan.text"
                                     glassmacs-recovery-directory))))
      (delete-directory glassmacs-recovery-directory t))))

(ert-deftest glassmacs-recovery-index-transaction-commits-and-clears-marker ()
  (let ((glassmacs-recovery-directory (make-temp-file "glassmacs-journal-" t)))
    (unwind-protect
        (progn
          (glassmacs-recovery--write-index-transaction
           "crash.eldata" '((:snapshot "saved.text")))
          (should-not (glassmacs-recovery--transaction-pending-p))
          (should (equal
                   (plist-get
                    (car (plist-get
                          (glassmacs-recovery--read-index "crash.eldata")
                          :buffers))
                    :snapshot)
                   "saved.text")))
      (delete-directory glassmacs-recovery-directory t))))

(ert-deftest glassmacs-recovery-crash-restore-does-not-replace-quit-index ()
  (let ((glassmacs-recovery-directory (make-temp-file "glassmacs-crash-" t)))
    (unwind-protect
        (progn
          (glassmacs-recovery--write-index-transaction
           "buffers.eldata" '((:id "saved" :name "saved" :modified nil)))
          (glassmacs-recovery--write-index-transaction
           "crash.eldata" '((:id "crashed" :name "crashed" :modified nil)))
          (let ((before (with-temp-buffer
                          (insert-file-contents (glassmacs-recovery--manifest-path))
                          (buffer-string))))
            (should (= (glassmacs-recovery-restore-crash) 0))
            (should (equal before
                           (with-temp-buffer
                             (insert-file-contents
                              (glassmacs-recovery--manifest-path))
                             (buffer-string))))))
      (delete-directory glassmacs-recovery-directory t))))

(ert-deftest glassmacs-recovery-direct-kill-guard-blocks-unsaved-documents ()
  (let ((glassmacs-preserve-open-buffers-on-quit nil)
        (glassmacs-recovery--save-reviewed-quit nil)
        (buffer (generate-new-buffer "direct-quit-guard-test")))
    (unwind-protect
        (progn
          (with-current-buffer buffer (insert "unsaved"))
          (should-not (glassmacs-recovery--quit-safety-check))
          (let ((glassmacs-recovery--save-reviewed-quit t))
            (should (glassmacs-recovery--quit-safety-check))))
      (with-current-buffer buffer (set-buffer-modified-p nil))
      (kill-buffer buffer))))

(ert-deftest glassmacs-recovery-quarantine-requires-separate-startups ()
  (let ((glassmacs-recovery-directory (make-temp-file "glassmacs-expire-" t))
        (glassmacs-recovery-quarantine-days 90)
        (glassmacs-recovery-auto-expire-quarantine t)
        (glassmacs-recovery--quarantine-session-reviewed nil))
    (unwind-protect
        (progn
          (glassmacs-recovery--write-private
           (expand-file-name "orphan.text" glassmacs-recovery-directory) "old")
          (cl-letf (((symbol-function 'display-graphic-p) (lambda (&optional _) t))
                    ((symbol-function 'read-char-choice) (lambda (&rest _) ?n)))
            (let ((noninteractive nil)
                  (now (+ (float-time) (* 100 86400))))
              (glassmacs-recovery--quarantine-review now)
              (should (file-exists-p
                       (expand-file-name "orphan.text" glassmacs-recovery-directory)))
              (should (= (plist-get (car (glassmacs-recovery--quarantine-state))
                                    :reviews) 1))
              ;; Re-running within one session must not advance the state.
              (glassmacs-recovery--quarantine-review now)
              (should (= (plist-get (car (glassmacs-recovery--quarantine-state))
                                    :reviews) 1))
              (setq glassmacs-recovery--quarantine-session-reviewed nil)
              (glassmacs-recovery--quarantine-review now)
              (should (file-exists-p
                       (expand-file-name "orphan.text" glassmacs-recovery-directory)))
              (should (plist-get (car (glassmacs-recovery--quarantine-state))
                                 :queued))
              (setq glassmacs-recovery--quarantine-session-reviewed nil)
              (glassmacs-recovery--quarantine-review now)
              (should-not (file-exists-p
                           (expand-file-name "orphan.text"
                                             glassmacs-recovery-directory)))))))
      (delete-directory glassmacs-recovery-directory t)))

(ert-deftest glassmacs-buffer-placement-missing-frame-keeps-original ()
  (save-window-excursion
    (let ((buffer (generate-new-buffer " *glassmacs-missing-target*")))
      (unwind-protect
          (progn
            (switch-to-buffer buffer)
            (should-error (glassmacs-move-buffer-to 'replace nil))
            (should (eq (window-buffer (selected-window)) buffer))
            (should (buffer-live-p buffer)))
        (kill-buffer buffer)))))

(ert-deftest glassmacs-buffer-placement-show-retains-source ()
  (save-window-excursion
    (delete-other-windows)
    (let ((buffer (generate-new-buffer " *glassmacs-show-source*")))
      (unwind-protect
          (progn
            (switch-to-buffer buffer)
            (let* ((source (selected-window))
                   (destination (glassmacs-show-buffer-in
                                 'split-below (selected-frame) source)))
              (should (window-live-p source))
              (should (eq (window-buffer source) buffer))
              (should (eq (window-buffer destination) buffer))))
        (kill-buffer buffer)))))

(ert-deftest glassmacs-buffer-placement-move-preserves-process ()
  (save-window-excursion
    (delete-other-windows)
    (let* ((buffer (generate-new-buffer " *glassmacs-live-console*"))
           (process (start-process "glassmacs-placement-test" buffer "cat")))
      (unwind-protect
          (progn
            (switch-to-buffer buffer)
            (let ((source (selected-window)))
              (glassmacs-move-buffer-to 'split-right (selected-frame) source)
              (should (buffer-live-p buffer))
              (should (process-live-p process))
              (should (eq (process-buffer process) buffer))))
        (when (process-live-p process) (delete-process process))
        (kill-buffer buffer)))))


(ert-deftest glassmacs-session-label-uses-current-console-directory ()
  (let ((buffer (generate-new-buffer " *glassmacs-dir-console*")))
    (unwind-protect
        (let ((session (glassmacs-session--make
                        :id "R-99" :name "R-test" :buffer buffer
                        :directory "/old-registration-directory/")))
          (with-current-buffer buffer
            (setq default-directory temporary-file-directory))
          (let ((label (glassmacs-sessions--describe session)))
            (should (string-match-p "R-99" label))
            (should (string-match-p
                     (regexp-quote
                      (abbreviate-file-name temporary-file-directory))
                     label))
            (should-not (string-match-p "old-registration-directory" label))))
      (kill-buffer buffer))))

(ert-deftest glassmacs-buffer-move-preserves-document-directory ()
  (save-window-excursion
    (delete-other-windows)
    (let ((buffer (generate-new-buffer " *glassmacs-document-directory*"))
          (directory temporary-file-directory))
      (unwind-protect
          (progn
            (with-current-buffer buffer (setq default-directory directory))
            (switch-to-buffer buffer)
            (glassmacs-move-buffer-to 'split-right (selected-frame) (selected-window))
            (should (equal (buffer-local-value 'default-directory buffer)
                           directory)))
        (kill-buffer buffer)))))


(ert-deftest glassmacs-buffer-move-undo-preserves-unrelated-view ()
  (save-window-excursion
    (delete-other-windows)
    (let ((original (generate-new-buffer " *glassmacs-undo-original*"))
          (unrelated (generate-new-buffer " *glassmacs-undo-unrelated*"))
          (glassmacs-buffer-placement--last-move nil))
      (unwind-protect
          (progn
            (switch-to-buffer original)
            (let ((source (selected-window)))
              (glassmacs-move-buffer-to 'split-right (selected-frame) source)
              (should (eq (window-buffer (selected-window)) original))
              (glassmacs-undo-last-buffer-move)
              (should (get-buffer-window original))
              (should (buffer-live-p unrelated))
              (should-not glassmacs-buffer-placement--last-move)))
        (kill-buffer original)
        (kill-buffer unrelated)))))

(ert-deftest glassmacs-buffer-placement-context-menu-does-not-store-target ()
  (let ((glassmacs-buffer-placement--clicked-window nil)
        (menu (make-sparse-keymap)))
    (glassmacs-buffer-placement--context-menu menu nil)
    (should-not glassmacs-buffer-placement--clicked-window)
    (should (lookup-key menu [glassmacs-move-buffer]))
    (should (lookup-key menu [glassmacs-show-buffer]))))

(defmacro glassmacs-test--with-isolated-tab-bar (&rest body)
  (declare (indent 0))
  `(let* ((frame (selected-frame))
          (saved-tabs (frame-parameter frame 'tabs))
          (tab-bar-mode nil))
     (unwind-protect
         (save-window-excursion
           (tab-bar-mode 1)
           (delete-other-windows)
           ,@body)
       (set-frame-parameter frame 'tabs saved-tabs))))

(ert-deftest glassmacs-buffer-move-between-same-frame-tabs-and-undo ()
  (glassmacs-test--with-isolated-tab-bar
    (let ((buffer (generate-new-buffer " *glassmacs-tab-move*"))
          (glassmacs-buffer-placement--last-move nil))
      (unwind-protect
          (progn
            (switch-to-buffer buffer)
            (let* ((source (selected-window))
                   (source-tab (1+ (tab-bar--current-tab-index))))
              (glassmacs-move-buffer-to 'new-tab (selected-frame) source)
              (let ((destination-tab (1+ (tab-bar--current-tab-index))))
                (should (not (= source-tab destination-tab)))
                (should (eq (window-buffer (selected-window)) buffer))
                (tab-bar-select-tab source-tab)
                (should (window-live-p source))
                (should-not (eq (window-buffer source) buffer))
                (tab-bar-select-tab destination-tab)
                (should (eq (window-buffer (selected-window)) buffer))
                (tab-bar-select-tab source-tab)
                (glassmacs-undo-last-buffer-move)
                (should (eq (window-buffer source) buffer))
                (tab-bar-select-tab destination-tab)
                (should-not (eq (window-buffer (selected-window)) buffer))))
        (when (buffer-live-p buffer) (kill-buffer buffer)))))))

(ert-deftest glassmacs-buffer-move-from-previously-inactive-tab ()
  (glassmacs-test--with-isolated-tab-bar
    (let ((buffer (generate-new-buffer " *glassmacs-inactive-tab-source*"))
          (other (generate-new-buffer " *glassmacs-inactive-tab-other*"))
          (glassmacs-buffer-placement--last-move nil))
      (unwind-protect
          (progn
            (switch-to-buffer buffer)
            (let* ((source-tab (1+ (tab-bar--current-tab-index)))
                   (source (selected-window)))
              (tab-bar-new-tab)
              (switch-to-buffer other)
              (tab-bar-select-tab source-tab)
              (should (eq (window-buffer source) buffer))
              (glassmacs-move-buffer-to 'new-tab (selected-frame) source)
              (should (eq (window-buffer (selected-window)) buffer))
              (tab-bar-select-tab source-tab)
              (should-not (eq (window-buffer source) buffer))))
        (kill-buffer buffer)
        (kill-buffer other)))))

(ert-deftest glassmacs-buffer-move-to-tab-enables-tabs-without-duplicating-source ()
  (let* ((frame (selected-frame))
         (saved-tabs (frame-parameter frame 'tabs))
         (buffer (generate-new-buffer " *glassmacs-tab-mode-off*"))
         (glassmacs-buffer-placement--last-move nil)
         (tab-bar-mode nil))
    (unwind-protect
        (save-window-excursion
          (set-frame-parameter frame 'tabs nil)
          (delete-other-windows)
          (switch-to-buffer buffer)
          (let ((source (selected-window)))
            (should-not tab-bar-mode)
            (glassmacs-move-buffer-to 'new-tab frame source)
            (should tab-bar-mode)
            (should (= (length (tab-bar-tabs)) 2))
            (tab-bar-select-tab 1)
            (should (window-live-p source))
            (should-not (eq (window-buffer source) buffer))))
      (when (buffer-live-p buffer) (kill-buffer buffer))
      (set-frame-parameter frame 'tabs saved-tabs))))

(ert-deftest glassmacs-buffer-move-preserves-existing-destination-pane ()
  (save-window-excursion
    (delete-other-windows)
    (let ((buffer (generate-new-buffer " *glassmacs-pane-move*"))
          (existing (generate-new-buffer " *glassmacs-existing-destination*"))
          (glassmacs-buffer-placement--last-move nil))
      (unwind-protect
          (progn
            (switch-to-buffer buffer)
            (let ((source (selected-window)))
              (let ((destination (split-window-right)))
                (set-window-buffer destination existing)
                (select-window destination)
                (glassmacs-move-buffer-to
                 'split-below (selected-frame) source)
                (should (window-live-p destination))
                (should (eq (window-buffer destination) existing))
                (should (get-buffer-window buffer)))))
        (kill-buffer buffer)
        (kill-buffer existing)))))

(ert-deftest glassmacs-buffer-move-undo-preserves-changed-source-pane ()
  (glassmacs-test--with-isolated-tab-bar
    (let ((buffer (generate-new-buffer " *glassmacs-changed-source*"))
          (unrelated (generate-new-buffer " *glassmacs-changed-pane*"))
          (glassmacs-buffer-placement--last-move nil))
      (unwind-protect
          (progn
            (switch-to-buffer buffer)
            (let* ((source (selected-window))
                   (source-tab (1+ (tab-bar--current-tab-index))))
              (glassmacs-move-buffer-to 'new-tab (selected-frame) source)
              (tab-bar-select-tab source-tab)
              (switch-to-buffer unrelated)
              (glassmacs-undo-last-buffer-move)
              (should (eq (window-buffer source) unrelated))
              (should (get-buffer-window buffer))
              (should (buffer-live-p unrelated))))
        (kill-buffer buffer)
        (kill-buffer unrelated)))))

(ert-deftest glassmacs-buffer-move-undo-restores-after-original-window-deleted ()
  (save-window-excursion
    (delete-other-windows)
    (let ((buffer (generate-new-buffer " *glassmacs-deleted-source*"))
          (unrelated (generate-new-buffer " *glassmacs-deleted-unrelated*"))
          (glassmacs-buffer-placement--last-move nil))
      (unwind-protect
          (progn
            (switch-to-buffer buffer)
            (let ((source (selected-window)))
              (split-window-right)
              (set-window-buffer (next-window) unrelated)
              (select-window source)
              (glassmacs-move-buffer-to 'split-below (selected-frame) source)
              (should-not (window-live-p source))
              (glassmacs-undo-last-buffer-move)
              (should (get-buffer-window buffer))
              (should (buffer-live-p unrelated))
              (should (eq (window-buffer (get-buffer-window unrelated))
                          unrelated))))
        (kill-buffer buffer)
        (kill-buffer unrelated)))))

(ert-deftest glassmacs-buffer-placement-context-menu-targets-clicked-pane ()
  (save-window-excursion
    (delete-other-windows)
    (let* ((menu (make-sparse-keymap))
           (clicked (selected-window))
           observed)
      (split-window-right)
      (setq clicked (next-window))
      (cl-letf (((symbol-function 'posn-window)
                 (lambda (_) clicked))
                ((symbol-function 'completing-read)
                 (lambda (&rest _) "new-frame"))
                ((symbol-function 'glassmacs-move-buffer-to)
                 (lambda (placement frame source)
                   (setq observed (list placement frame source))))
                ((symbol-function 'glassmacs-show-buffer-in)
                 (lambda (placement frame source)
                   (setq observed (list placement frame source)))))
        (glassmacs-buffer-placement--context-menu menu 'test-click)
        (funcall (lookup-key menu [glassmacs-move-buffer]))
        (should (eq (nth 2 observed) clicked))
        (should (eq (car observed) 'new-frame))
        (setq observed nil)
        (funcall (lookup-key menu [glassmacs-show-buffer]))
        (should (eq (nth 2 observed) clicked))
        (should (eq (car observed) 'new-frame))))))

(ert-deftest glassmacs-buffer-move-retains-source-if-destination-creation-fails ()
  (save-window-excursion
    (delete-other-windows)
    (let ((buffer (generate-new-buffer " *glassmacs-failed-move*"))
          (glassmacs-buffer-placement--last-move nil))
      (unwind-protect
          (progn
            (switch-to-buffer buffer)
            (let ((source (selected-window)))
              (cl-letf (((symbol-function 'glassmacs-buffer-placement--display)
                         (lambda (&rest _)
                           (error "Destination creation failed"))))
                (should-error
                 (glassmacs-move-buffer-to
                  'split-right (selected-frame) source)))
              (should (window-live-p source))
              (should (eq (window-buffer source) buffer))
              (should (buffer-live-p buffer))
              (should-not glassmacs-buffer-placement--last-move)))
        (kill-buffer buffer)))))

(ert-deftest glassmacs-buffer-move-preserves-buffer-state-and-process ()
  (save-window-excursion
    (delete-other-windows)
    (let* ((buffer (generate-new-buffer " *glassmacs-stateful-console*"))
           (process (start-process "glassmacs-stateful-placement" buffer "cat"))
           (directory temporary-file-directory)
           (contents "first line\nsecond line\n"))
      (unwind-protect
          (progn
            (with-current-buffer buffer
              (erase-buffer)
              (insert contents)
              (setq default-directory directory)
              (goto-char (+ (point-min) 4))
              (set-buffer-modified-p t))
            (switch-to-buffer buffer)
            (let* ((source (selected-window))
                   (expected-point (+ (point-min) 4)))
              (set-window-point source expected-point)
              (let ((destination
                     (glassmacs-move-buffer-to
                      'split-right (selected-frame) source)))
                (should (equal (with-current-buffer buffer (buffer-string))
                               contents))
                (should (buffer-modified-p buffer))
                (should (= (window-point destination) expected-point))
                (should (equal (buffer-local-value 'default-directory buffer)
                               directory))
                (should (process-live-p process))
                (should (eq (process-buffer process) buffer)))))
        (when (process-live-p process) (delete-process process))
        (kill-buffer buffer)))))

(ert-deftest glassmacs-p0-close-cancel-does-not-kill-earlier-documents ()
  "A later Cancel must leave earlier documents and their edits intact."
  (let ((first (generate-new-buffer "Glassmacs P0 First"))
        (second (generate-new-buffer "Glassmacs P0 Second")))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (switch-to-buffer first)
          (let ((left (selected-window))
                (right (split-window-right))
                (answers '(?d ?c)))
            (set-window-buffer right second)
            (dolist (buffer (list first second))
              (with-current-buffer buffer
                (insert "unsaved")
                (set-buffer-modified-p t)))
            (cl-letf (((symbol-function 'read-multiple-choice)
                       (lambda (&rest _) (list (pop answers)))))
              (should-not (glassmacs--close-documents-in-windows
                           (list left right))))
            (should (buffer-live-p first))
            (should (buffer-live-p second))
            (should (buffer-modified-p first))
            (should (buffer-modified-p second))))
      (dolist (buffer (list first second))
        (when (buffer-live-p buffer)
          (with-current-buffer buffer (set-buffer-modified-p nil))
          (kill-buffer buffer))))))

(ert-deftest glassmacs-p0-console-frame-close-honors-cancel ()
  "The native frame-close path must consult console close protection."
  (let ((frame (selected-frame))
        (called nil))
    (cl-letf (((symbol-function 'glassmacs--confirm-console-windows-close)
               (lambda (windows)
                 (setq called windows)
                 nil))
              ((symbol-function 'glassmacs--close-documents-in-windows)
               (lambda (_) (ert-fail "Documents must not close after Cancel"))))
      (should-not (glassmacs-close-frame-documents frame))
      (should called))))

(ert-deftest glassmacs-p0-discard-kill-veto-restores-modified-state ()
  (let ((buffer (generate-new-buffer "Glassmacs P0 Veto")))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (switch-to-buffer buffer)
          (with-current-buffer buffer
            (insert "unsaved")
            (set-buffer-modified-p t))
          (cl-letf (((symbol-function 'read-multiple-choice)
                     (lambda (&rest _) '(?d "don't save")))
                    ((symbol-function 'kill-buffer)
                     (lambda (&optional _) nil)))
            (should-not
             (glassmacs--close-documents-in-windows (list (selected-window)))))
          (should (buffer-live-p buffer))
          (should (buffer-modified-p buffer)))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer (set-buffer-modified-p nil))
        (kill-buffer buffer)))))

(ert-deftest glassmacs-p0-close-save-failure-preserves-document ()
  "A failed Save must leave the modified document and its view intact."
  (let ((buffer (generate-new-buffer "Glassmacs P0 Save Failure")))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (switch-to-buffer buffer)
          (with-current-buffer buffer (insert "not saved"))
          (cl-letf (((symbol-function 'read-multiple-choice)
                     (lambda (&rest _) '(?s "save")))
                    ((symbol-function 'save-buffer)
                     (lambda (&rest _) (error "Simulated write failure"))))
            (should-not (glassmacs--close-documents-in-windows
                         (list (selected-window)))))
          (should (buffer-live-p buffer))
          (should (buffer-modified-p buffer))
          (should (eq (window-buffer (selected-window)) buffer)))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer (set-buffer-modified-p nil))
        (kill-buffer buffer)))))

(ert-deftest glassmacs-p0-close-one-view-preserves-modified-buffer ()
  "Closing one presentation must not kill a document still shown elsewhere."
  (let ((buffer (generate-new-buffer "Glassmacs P0 Shared")))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (switch-to-buffer buffer)
          (let ((left (selected-window))
                (right (split-window-right)))
            (set-window-buffer right buffer)
            (with-current-buffer buffer (insert "shared edits"))
            (cl-letf (((symbol-function 'read-multiple-choice)
                       (lambda (&rest _) (ert-fail "Unexpected save prompt"))))
              (should (glassmacs--close-documents-in-windows (list left))))
            (should (buffer-live-p buffer))
            (should (buffer-modified-p buffer))
            (should (eq (window-buffer right) buffer))))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer (set-buffer-modified-p nil))
        (kill-buffer buffer)))))

(ert-deftest glassmacs-p0-modified-scratch-is-a-document ()
  "A modified scratch buffer must participate in document-close review."
  (let ((buffer (generate-new-buffer "*scratch*")))
    (unwind-protect
        (with-current-buffer buffer
          (insert "important notes")
          (cl-letf (((symbol-function 'buffer-name)
                     (lambda (&optional candidate)
                       (if (eq (or candidate (current-buffer)) buffer)
                           "*scratch*"
                         "other"))))
            (should (glassmacs--ordinary-document-buffer-p buffer))
            (should (glassmacs--document-buffer-needs-saving-p buffer))))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer (set-buffer-modified-p nil))
        (kill-buffer buffer)))))

(ert-deftest glassmacs-p0-discard-kill-error-restores-modified-state ()
  "A failing kill hook must not clear unsaved changes."
  (let ((buffer (generate-new-buffer "Glassmacs P0 Kill Error")))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (switch-to-buffer buffer)
          (with-current-buffer buffer (insert "unsaved"))
          (cl-letf (((symbol-function 'read-multiple-choice)
                     (lambda (&rest _) '(?d "don't save")))
                    ((symbol-function 'kill-buffer)
                     (lambda (&optional _) (error "Simulated kill failure"))))
            (should-error
             (glassmacs--close-documents-in-windows
              (list (selected-window)))))
          (should (buffer-live-p buffer))
          (should (buffer-modified-p buffer)))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer (set-buffer-modified-p nil))
        (kill-buffer buffer)))))

(ert-deftest glassmacs-p0-r-editor-region-submits-queue-snapshot ()
  "Queued R source is copied and ESS's synchronous evaluator is bypassed."
  (with-temp-buffer
    (insert "x <- 1\ny <- 2\n")
    (let ((glassmacs-r-queue-editor-submissions t)
          submitted)
      (cl-letf (((symbol-function 'glassmacs-r-resolve-source-target)
                 (lambda () 'mock-session))
               ((symbol-function 'glassmacs-queue-submit)
                 (lambda (source session origin)
                   (setq submitted (list source session origin))
                   :queued))
                ((symbol-function 'ess-eval-region)
                 (lambda (&rest _) (ert-fail "ESS bypassed the queue"))))
        (should (eq (glassmacs-r-send-region (point-min) (point-max))
                    :queued)))
      (should (equal (car submitted) "x <- 1\ny <- 2\n"))
      (should (eq (plist-get (nth 2 submitted) :operation) 'region))
      (erase-buffer)
      (should (equal (car submitted) "x <- 1\ny <- 2\n")))))

(ert-deftest glassmacs-p0-r-editor-line-queues-without-waiting ()
  "Submitting a line uses the queue and does not invoke ESS directly."
  (with-temp-buffer
    (insert "Sys.sleep(10)\nprint(1)\n")
    (goto-char (point-min))
    (let ((glassmacs-r-queue-editor-submissions t)
          submitted)
      (cl-letf (((symbol-function 'glassmacs-r-resolve-source-target)
                 (lambda () 'mock-session))
               ((symbol-function 'glassmacs-queue-submit)
                 (lambda (source &rest _)
                   (setq submitted source)
                   :queued))
                ((symbol-function 'ess-eval-line)
                 (lambda (&rest _) (ert-fail "ESS bypassed the queue"))))
        (should (eq (glassmacs-r-send-line) :queued)))
      (should (equal submitted "Sys.sleep(10)")))))

(ert-deftest glassmacs-p0-r-help-placement-preserves-source-pane ()
  "ESS Help opens in a dedicated side pane in a terminal frame."
  (let ((source (generate-new-buffer "Glassmacs P0 Help Source"))
        (help (generate-new-buffer "Glassmacs P0 Help")))
    (unwind-protect
        (save-window-excursion
          (delete-other-windows)
          (switch-to-buffer source)
          (with-current-buffer help
            (setq-local major-mode 'ess-help-mode))
          (let ((glassmacs-r-help-placement 'side-right)
                (source-window (selected-window)))
            (should (glassmacs-r--help-buffer-p help nil))
            (let ((help-window (glassmacs-r--display-help help nil)))
              (should (window-live-p help-window))
              (should (eq (window-buffer source-window) source))
              (should (eq (window-buffer help-window) help)))))
      (dolist (buffer (list source help))
        (when (buffer-live-p buffer)
          (kill-buffer buffer))))))

(ert-deftest glassmacs-p0-r-function-queues-source-snapshot ()
  "Function execution queues a copied definition instead of direct ESS evaluation."
  (with-temp-buffer
    (insert "f <- function(x) { x + 1 }\n")
    (let ((glassmacs-r-queue-editor-submissions t)
          submitted)
      (cl-letf (((symbol-function 'glassmacs-r-resolve-source-target)
                 (lambda () 'mock-session))
               ((symbol-function 'glassmacs-r--function-source)
                 (lambda () "f <- function(x) { x + 1 }"))
                ((symbol-function 'glassmacs-queue-submit)
                 (lambda (source _session origin)
                   (setq submitted (list source origin))
                   :queued))
                ((symbol-function 'ess-eval-function)
                 (lambda (&rest _) (ert-fail "Direct ESS execution bypassed queue"))))
        (should (eq (glassmacs-r-send-function) :queued)))
      (should (equal (car submitted) "f <- function(x) { x + 1 }"))
      (should (eq (plist-get (cadr submitted) :operation) 'function)))))

(ert-deftest glassmacs-p0-native-frame-close-cancel-preserves-frame ()
  "Native close cancellation must not call the original frame handler."
  (let ((called nil))
    (cl-letf (((symbol-function 'posn-window) (lambda (&rest _) (selected-frame)))
              ((symbol-function 'event-start) (lambda (&rest _) nil))
              ((symbol-function 'glassmacs-close-frame-documents)
               (lambda (_frame) nil)))
      (should-not
       (glassmacs--handle-delete-frame-preserving-app
        (lambda (&rest _) (setq called t)) 'mock-event))
      (should-not called))))

(ert-deftest glassmacs-p0-native-frame-close-continues-after-review ()
  "A reviewed native frame close delegates when final-frame hiding is inapplicable."
  (let ((called nil))
    (cl-letf (((symbol-function 'posn-window) (lambda (&rest _) (selected-frame)))
              ((symbol-function 'event-start) (lambda (&rest _) nil))
              ((symbol-function 'glassmacs-close-frame-documents)
               (lambda (_frame) t)))
      (glassmacs--handle-delete-frame-preserving-app
       (lambda (&rest _) (setq called t)) 'mock-event)
      (should called))))

(ert-deftest glassmacs-p0-direct-quit-rejects-dirty-document ()
  "A direct quit cannot bypass recovery's unsaved-document safety guard."
  (let ((buffer (generate-new-buffer "Glassmacs P0 Quit Guard"))
        (glassmacs-preserve-open-buffers-on-quit nil)
        (glassmacs-recovery--save-reviewed-quit nil))
    (unwind-protect
        (progn
          (with-current-buffer buffer (insert "unsaved"))
          (cl-letf (((symbol-function 'glassmacs-recovery--documents)
                     (lambda () (list buffer))))
            (should-not (glassmacs-recovery--quit-safety-check))
            (let ((glassmacs-recovery--save-reviewed-quit t))
              (should (glassmacs-recovery--quit-safety-check)))))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer (set-buffer-modified-p nil))
        (kill-buffer buffer)))))

(ert-deftest glassmacs-alpha3-help-recognizes-uninitialized-ess-buffer ()
  "The unified Help rule recognizes buffers before ESS installs help mode."
  (let ((buffer (generate-new-buffer "*help[R] glm")))
    (unwind-protect
        (progn
          (should (glassmacs-r--help-buffer-p buffer nil))
          (should (glassmacs-r--help-buffer-p (buffer-name buffer) nil)))
      (kill-buffer buffer))))

(ert-deftest glassmacs-alpha3-help-installs-only-one-rule ()
  "Repeated R Help initialization never installs competing display rules."
  (let ((display-buffer-alist
         (copy-tree display-buffer-alist)))
    (glassmacs-r-install-help-display)
    (glassmacs-r-ui--install-help-display)
    (should (= 1 (cl-count 'glassmacs-r--help-buffer-p
                            display-buffer-alist :key #'car)))
    (should-not (assq 'glassmacs-r-ui--ess-help-buffer-p
                      display-buffer-alist))))

(ert-deftest glassmacs-focus-hidden-tab-restores-selection-on-miss ()
  "A failed tab search leaves the original tab selected."
  (let ((tab-bar-mode t)
        (tab-bar-tabs-function (lambda (_frame) '(one two three)))
        (current 2)
        (buffer (generate-new-buffer " *glassmacs-missing-tab*")))
    (unwind-protect
        (cl-letf (((symbol-function 'tab-bar--current-tab-index)
                   (lambda () (1- current)))
                  ((symbol-function 'tab-bar-select-tab)
                   (lambda (index) (setq current index)))
                  ((symbol-function 'get-buffer-window)
                   (lambda (&rest _) nil)))
          (should-not (glassmacs--focus-buffer-in-existing-tab
                       buffer (selected-frame)))
          (should (= current 2)))
      (kill-buffer buffer))))

(ert-deftest glassmacs-focus-hidden-tab-selects-matching-view ()
  "An existing tab view is focused without manufacturing a new view."
  (let ((tab-bar-mode t)
        (tab-bar-tabs-function (lambda (_frame) '(one two)))
        (current 1)
        (buffer (window-buffer (selected-window))))
    (cl-letf (((symbol-function 'tab-bar--current-tab-index)
               (lambda () (1- current)))
              ((symbol-function 'tab-bar-select-tab)
               (lambda (index) (setq current index)))
              ((symbol-function 'get-buffer-window)
               (lambda (_buffer _frame)
                 (and (= current 2) (selected-window))))
              ((symbol-function 'select-frame-set-input-focus)
               (lambda (&rest _) nil)))
      (should (eq (glassmacs--focus-buffer-in-existing-tab
                   buffer (selected-frame))
                  (selected-window)))
      (should (= current 2)))))

(ert-deftest glassmacs-alpha3-presentation-reuses-visible-document ()
  "Opening a visible buffer must not replace another buffer or make a frame."
  (let ((buffer (window-buffer (selected-window)))
        (created nil))
    (cl-letf (((symbol-function 'make-frame)
               (lambda (&rest _) (setq created t)
                 (error "Unexpected frame creation")))
              ((symbol-function 'select-frame-set-input-focus)
               (lambda (&rest _) nil)))
      (should (eq (glassmacs-present-buffer buffer 'open 'new-frame)
                  (selected-window)))
      (should-not created))))

(ert-deftest glassmacs-preferences-display-checks-view-suitability ()
  "Preferences reuse requires a suitable existing view."
  (save-window-excursion
    (let ((buffer (generate-new-buffer "*Customize Group: Glassmacs Test*"))
          (glassmacs-preferences-opening-policy 'reuse-current)
          (checks 0))
      (unwind-protect
          (progn
            (delete-other-windows)
            (switch-to-buffer buffer)
            (cl-letf (((symbol-function 'glassmacs-presentation-view-suitable-p)
                       (lambda (&rest _) (cl-incf checks) t)))
              (should (eq (glassmacs--display-preferences buffer nil)
                          (selected-window)))
              (should (= checks 1))))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest glassmacs-present-buffer-obeys-unsuitable-existing-view ()
  "An unsuitable visible view must not be focused or reused implicitly."
  (save-window-excursion
    (let ((source (generate-new-buffer " *glassmacs-suitability-source*"))
          (target (generate-new-buffer " *glassmacs-suitability-target*"))
          (checks 0))
      (unwind-protect
          (progn
            (delete-other-windows)
            (switch-to-buffer source)
            (let ((other (split-window-right)))
              (set-window-buffer other target)
              (select-window (get-buffer-window source))
              (cl-letf (((symbol-function 'glassmacs-presentation-view-suitable-p)
                         (lambda (&rest _) (cl-incf checks) nil)))
                (should (eq (glassmacs-present-buffer target 'open 'reuse-current)
                            (selected-window)))
                (should (eq (window-buffer (selected-window)) target))
                (should (= checks 1)))))
        (dolist (buffer (list source target))
          (when (buffer-live-p buffer) (kill-buffer buffer)))))))

(ert-deftest glassmacs-present-buffer-new-view-does-not-reuse-visible-view ()
  "An explicit new view uses a distinct presentation despite visibility."
  (save-window-excursion
    (let ((buffer (generate-new-buffer " *glassmacs-new-view*")))
      (unwind-protect
          (progn
            (delete-other-windows)
            (switch-to-buffer buffer)
            (let ((old (selected-window)))
              (cl-letf (((symbol-function 'glassmacs--ensure-visible-frame)
                         (lambda () nil)))
                (glassmacs-present-buffer buffer 'new-view 'reuse-current))
              (should-not (eq (selected-window) old))
              (should (eq (window-buffer (selected-window)) buffer))
              (should (eq (window-buffer old) buffer))))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest glassmacs-alpha3-interactive-find-file-is-remapped ()
  "Document-centric file visits are bound without advising Lisp find-file."
  (when (eq system-type 'darwin)
    (should (eq (lookup-key global-map [remap find-file])
                'glassmacs-find-file))
    (should (eq (lookup-key global-map (kbd "C-x C-f"))
                'glassmacs-find-file))))

(ert-deftest glassmacs-alpha3-document-chooser-focuses-existing ()
  "The document chooser delegates to focus intent, never replacement."
  (let ((buffer (generate-new-buffer "Glassmacs Chooser Fixture"))
        (seen nil))
    (unwind-protect
        (cl-letf (((symbol-function 'completing-read)
                   (lambda (_prompt choices &rest _)
                     (caar choices)))
                  ((symbol-function 'glassmacs-present-buffer)
                   (lambda (candidate intent &rest _)
                     (setq seen (list candidate intent)))))
          (cl-letf (((symbol-function 'glassmacs--ordinary-document-buffer-p)
                     (lambda (candidate) (eq candidate buffer))))
            (glassmacs-focus-open-document))
          (should (equal seen (list buffer 'focus))))
      (kill-buffer buffer))))

(ert-deftest glassmacs-alpha3-r-new-console-delegates-to-targeting ()
  "A new R console always invokes a new session, never resolves an old one."
  (let ((called nil))
    (cl-letf (((symbol-function 'glassmacs-r-start-and-target-session)
               (lambda () (setq called t) "new-session")))
      (should (equal (glassmacs-r-new-console) "new-session"))
      (should called))))

(ert-deftest glassmacs-alpha3-r-switch-console-prompts-with-multiple-sessions ()
  "Console switching selects from live sessions without creating a process."
  (let ((chosen nil)
        (session (progn (require 'glassmacs-sessions)
                        (glassmacs-session--make :id "alpha3-test"
                                                :buffer (current-buffer)))))
    (cl-letf (((symbol-function 'glassmacs-sessions-refresh)
               (lambda () (list session)))
              ((symbol-function 'glassmacs-sessions-live)
               (lambda () (list session)))
              ((symbol-function 'completing-read)
               (lambda (_prompt choices &rest _)
                 (setq chosen choices)
                 (caar choices)))
              ((symbol-function 'glassmacs-r-display-console)
               (lambda (buffer) buffer)))
      (glassmacs-r-switch-console)
      (should (= (length chosen) 1))
      (should (eq (cdar chosen) session)))))

(ert-deftest glassmacs-alpha4-console-label-does-not-rename-ess-process ()
  "Friendly console labels must not alter ESS's process identity."
  (require 'glassmacs-sessions)
  (let* ((session (glassmacs-session--make :id "r-1" :name "R-ESS"))
         (glassmacs-sessions--list (list session)))
    (cl-letf (((symbol-function 'glassmacs-sessions-live)
               (lambda () (list session))))
      (glassmacs-r-rename-console session "Analysis")
      (should (equal (glassmacs-session-display-label session) "Analysis"))
      (should (equal (glassmacs-session-name session) "R-ESS"))
      (should (string-match-p "Analysis" (glassmacs-sessions--describe session)))
      (glassmacs-r-rename-console session " ")
      (should-not (glassmacs-session-display-label session)))))


(ert-deftest glassmacs-alpha4-window-chooser-focuses-without-replacing ()
  "Window navigation selects an existing view, never presenting a buffer."
  (let ((window (selected-window))
        (seen nil))
    (cl-letf (((symbol-function 'glassmacs--window-navigation-choices)
               (lambda () (list (cons "Document — fixture" window))))
              ((symbol-function 'completing-read)
               (lambda (&rest _) "Document — fixture"))
              ((symbol-function 'select-frame-set-input-focus)
               (lambda (frame) (setq seen frame)))
              ((symbol-function 'glassmacs-present-buffer)
               (lambda (&rest _) (error "Unexpected buffer presentation"))))
      (should (eq (glassmacs-focus-open-window) window))
      (should (eq seen (window-frame window))))))

(ert-deftest glassmacs-alpha4-window-chooser-excludes-internal-buffers ()
  "Visible internal buffers are not user-facing window destinations."
  (with-temp-buffer
    (rename-buffer " *glassmacs-internal-window*" t)
    (let ((window (selected-window))
          (original (window-buffer (selected-window))))
      (unwind-protect
          (progn
            (set-window-buffer window (current-buffer))
            (should-not (cl-find-if
                         (lambda (entry) (eq (cdr entry) window))
                         (glassmacs--window-navigation-choices))))
        (set-window-buffer window original)))))


(ert-deftest glassmacs-alpha4-hide-console-never-terminates-process ()
  "Hiding a console must not kill its process or terminate its session."
  (require 'glassmacs-sessions)
  (let* ((console (generate-new-buffer " *alpha4-console*"))
         (session (glassmacs-session--make :id "alpha4" :buffer console))
         (window (selected-window))
         (original (window-buffer window))
         (glassmacs-r-console-placement 'current-window))
    (unwind-protect
        (progn
          (set-window-buffer window console)
          (cl-letf (((symbol-function 'glassmacs-sessions-resolve)
                     (lambda (&optional _) session))
                    ((symbol-function 'delete-process)
                     (lambda (&rest _) (error "Console process was terminated")))
                    ((symbol-function 'delete-frame)
                     (lambda (&rest _) (error "Unexpected frame deletion"))))
            (should (eq (glassmacs-r-hide-console) session))
            (should-not (eq (window-buffer window) console))
            (should (buffer-live-p console))))
      (set-window-buffer window original)
      (kill-buffer console))))


(ert-deftest glassmacs-alpha4-file-menu-dedup-is-idempotent ()
  "Repeated installation must not reintroduce duplicate open commands."
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin))
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _frame) t)))
      (glassmacs--install-document-menu)
      (glassmacs--install-document-menu))
    (should (eq (lookup-key global-map [menu-bar file open-file])
                'glassmacs-open-file))
    (should-not (lookup-key global-map [menu-bar file new-file]))))


(ert-deftest glassmacs-alpha4-file-menu-has-no-duplicate-native-actions ()
  "Document review, new window and quit each have one canonical menu."
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin))
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _) t)))
      (glassmacs--install-document-menu)
      (glassmacs--install-macos-menus)
      (glassmacs--install-macos-menus))
    (should (lookup-key global-map [menu-bar file glassmacs-review-unsaved]))
    (should-not (lookup-key global-map [menu-bar glassmacs review-unsaved]))
    (should-not (lookup-key global-map [menu-bar file glassmacs-new-window]))
    (should (lookup-key global-map [menu-bar window glassmacs-new-window]))
    (should-not (lookup-key global-map [menu-bar file glassmacs-quit]))))


(ert-deftest glassmacs-alpha4-file-menu-groups-recent-actions ()
  "Recent-file maintenance belongs in one submenu, not the File root."
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin))
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _) t)))
      (glassmacs--install-macos-menus)
      (glassmacs--install-macos-menus))
    (should (keymapp (lookup-key global-map
                                 [menu-bar file glassmacs-recent-files])))
    (should (eq (lookup-key global-map
                            [menu-bar file glassmacs-recent-files open])
                'glassmacs-open-recent-file))
    (should (eq (lookup-key global-map
                            [menu-bar file glassmacs-recent-files clear])
                'glassmacs-clear-recent-files))
    (should-not (lookup-key global-map [menu-bar file glassmacs-open-recent]))
    (should-not (lookup-key global-map [menu-bar file glassmacs-new-window]))
    (should (eq (lookup-key global-map [menu-bar window glassmacs-new-window])
                'glassmacs-new-window))))


(ert-deftest glassmacs-quit-review-cancel-never-saves-or-exits ()
  (with-temp-buffer
    (set-buffer-modified-p t)
    (let ((buffer (current-buffer)))
      (cl-letf (((symbol-function 'glassmacs-recovery--unsaved-documents)
                 (lambda () (list buffer)))
                ((symbol-function 'glassmacs-recovery--quit-decision)
                 (lambda (_) '(cancel . nil)))
                ((symbol-function 'save-buffers-kill-emacs)
                 (lambda (&rest _) (error "Unexpected quit"))))
        (should-not (glassmacs-recovery--quit-reviewed))
        (should (buffer-modified-p))))))

(ert-deftest glassmacs-quit-review-discard-restores-flags-on-veto ()
  (with-temp-buffer
    (set-buffer-modified-p t)
    (let ((buffer (current-buffer)))
      (cl-letf (((symbol-function 'glassmacs-recovery--unsaved-documents)
                 (lambda () (list buffer)))
                ((symbol-function 'glassmacs-recovery--quit-decision)
                 (lambda (_) '(discard . nil)))
                ((symbol-function 'save-buffers-kill-emacs)
                 (lambda (&rest _) nil)))
        (glassmacs-recovery--quit-reviewed)
        (should (buffer-modified-p))))))

(ert-deftest glassmacs-quit-review-checkbox-not-carried-between-documents ()
  "Each dialog independently returns an unchecked scope by default."
  (let ((first (generate-new-buffer " *quit-a*"))
        (second (generate-new-buffer " *quit-b*"))
        (calls 0))
    (unwind-protect
        (progn
          (with-current-buffer first (set-buffer-modified-p t))
          (with-current-buffer second (set-buffer-modified-p t))
          (cl-letf (((symbol-function 'glassmacs-recovery--unsaved-documents)
                     (lambda () (list first second)))
                    ((symbol-function 'glassmacs-recovery--quit-decision)
                     (lambda (_)
                       (setq calls (1+ calls))
                       '(discard . nil)))
                    ((symbol-function 'save-buffers-kill-emacs)
                     (lambda (&rest _) nil)))
            (glassmacs-recovery--quit-reviewed)
            (should (= calls 2))
            (should (buffer-modified-p first))
            (should (buffer-modified-p second))))
      (kill-buffer first)
      (kill-buffer second))))

(ert-deftest glassmacs-quit-review-explicit-all-applies-only-this-quit ()
  (let ((first (generate-new-buffer " *quit-all-a*"))
        (second (generate-new-buffer " *quit-all-b*"))
        (calls 0))
    (unwind-protect
        (progn
          (with-current-buffer first (set-buffer-modified-p t))
          (with-current-buffer second (set-buffer-modified-p t))
          (cl-letf (((symbol-function 'glassmacs-recovery--unsaved-documents)
                     (lambda () (list first second)))
                    ((symbol-function 'glassmacs-recovery--quit-decision)
                     (lambda (_)
                       (setq calls (1+ calls))
                       '(discard . t)))
                    ((symbol-function 'save-buffers-kill-emacs)
                     (lambda (&rest _) nil)))
            (glassmacs-recovery--quit-reviewed)
            (should (= calls 1))
            (glassmacs-recovery--quit-reviewed)
            (should (= calls 2))))
      (kill-buffer first)
      (kill-buffer second))))


(ert-deftest glassmacs-quit-fallback-scope-error-never-applies-to-all ()
  "A failed fallback scope prompt must not silently broaden a quit choice."
  (let ((buffer (generate-new-buffer "glassmacs-fallback-scope"))
        (prompts 0))
    (unwind-protect
        (cl-letf (((symbol-function 'glassmacs-recovery--native-quit-decision)
                   (lambda (_buffer) nil))
                  ((symbol-function 'read-multiple-choice)
                   (lambda (&rest _)
                     (cl-incf prompts)
                     (if (= prompts 1)
                         '(?d "Don't Save")
                       (error "Scope dialog unavailable")))))
          (should (equal (glassmacs-recovery--quit-decision buffer)
                         '(discard . nil)))
          (should (= prompts 2)))
      (kill-buffer buffer))))


(ert-deftest glassmacs-crash-index-records-visible-clean-document ()
  "Crash recovery tracks open clean files as well as dirty snapshots."
  (let* ((file (make-temp-file "glassmacs-crash-window-" nil ".txt" "clean"))
         (buffer (find-file-noselect file))
         (glassmacs-recovery-directory (make-temp-file "glassmacs-crash-index-" t))
         (glassmacs-recovery--session-index nil)
         (glassmacs-recovery--last-snapshots (make-hash-table :test 'equal)))
    (unwind-protect
        (save-window-excursion
          (set-window-buffer (selected-window) buffer)
          (cl-letf (((symbol-function 'glassmacs-recovery--documents)
                     (lambda () (list buffer)))
                    ((symbol-function 'glassmacs-recovery--open-window-records)
                     (lambda () (list (list :buffers (list
                                                        (with-current-buffer buffer
                                                          (glassmacs-recovery--id))))))))
            (glassmacs-recovery--periodic-snapshot)
            (let* ((index (glassmacs-recovery--read-index
                           (glassmacs-recovery--session-index)))
                   (record (car (plist-get index :buffers))))
              (should (equal (plist-get record :file) file))
              (should-not (plist-get record :modified))
              (should (plist-get index :windows)))))
      (when (buffer-live-p buffer) (kill-buffer buffer))
      (delete-file file)
      (delete-directory glassmacs-recovery-directory t))))


(ert-deftest glassmacs-crash-restore-rejects-unbounded-frame-geometry ()
  "Malformed recovery data must not create enormous or invalid windows."
  (should-not (glassmacs-recovery--safe-frame-dimension -1 20 500))
  (should-not (glassmacs-recovery--safe-frame-dimension 100000 20 500))
  (should-not (glassmacs-recovery--safe-frame-dimension "500" 20 500))
  (should (= 100 (glassmacs-recovery--safe-frame-dimension 100 20 500))))

(ert-deftest glassmacs-crash-restore-skips-unavailable-document-ids ()
  "A missing recovery buffer ID must not create an empty frame."
  (let ((created 0))
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'make-frame)
               (lambda (&rest _) (cl-incf created) (error "Unexpected frame"))))
      (glassmacs-recovery--restore-window-layout
       '(:windows ((:buffers ("nonexistent-recovery-document-id")
                    :width 100 :height 40))))
      (should (= created 0)))))


(ert-deftest glassmacs-crash-restore-view-rejects-invalid-positions ()
  "Corrupt cursor and scroll offsets cannot escape the buffer bounds."
  (with-temp-buffer
    (insert "first\nsecond\nthird\n")
    (let ((window (selected-window)))
      (save-window-excursion
        (set-window-buffer window (current-buffer))
        (set-window-point window 3)
        (glassmacs-recovery--restore-view
         window '(:point -50 :start 999999))
        (should (= (window-point window) 3))
        (glassmacs-recovery--restore-view
         window '(:point 8 :start 1))
        (should (= (window-point window) 8))))))


(ert-deftest glassmacs-window-content-inset-is-configurable ()
  "The macOS content inset is modest and remains user-adjustable."
  (should (custom-variable-p 'glassmacs-window-content-inset))
  (should (integerp glassmacs-window-content-inset))
  (should (<= 0 glassmacs-window-content-inset 40)))


(ert-deftest glassmacs-crash-frame-position-is-bounded ()
  "Restoration rejects malicious or nonsensical screen coordinates."
  (should (= -120 (glassmacs-recovery--safe-frame-dimension
                    -120 -10000 10000)))
  (should (= 400 (glassmacs-recovery--safe-frame-dimension
                   400 -10000 10000)))
  (should-not (glassmacs-recovery--safe-frame-dimension
               '(eval (delete-directory "/")) -10000 10000))
  (should-not (glassmacs-recovery--safe-frame-dimension
               1000000000 -10000 10000)))


(ert-deftest glassmacs-focus-open-document-rejects-utility-buffers ()
  "Explicit document navigation never treats an R console as a document."
  (let ((buffer (generate-new-buffer "*glassmacs-navigation-utility*")))
    (unwind-protect
        (should-error (glassmacs-focus-open-document buffer)
                      :type 'user-error)
      (kill-buffer buffer))))

(ert-deftest glassmacs-focus-open-document-delegates-to-focus-intent ()
  "Navigation uses the explicit focus intent, not ordinary opening."
  (let ((buffer (generate-new-buffer "glassmacs-navigation-document"))
        called)
    (unwind-protect
        (progn
          (cl-letf (((symbol-function 'glassmacs-present-buffer)
                     (lambda (&rest args) (setq called args) 'found)))
            (should (eq (glassmacs-focus-open-document buffer) 'found)))
          (should (equal called (list buffer 'focus))))
      (kill-buffer buffer))))

(ert-deftest glassmacs-window-menu-exposes-document-navigation ()
  "The native Window menu provides explicit tab-aware document focus."
  (let ((global-map (copy-keymap global-map))
        (system-type 'darwin))
    (cl-letf (((symbol-function 'display-graphic-p)
               (lambda (&optional _) t)))
      (glassmacs--install-macos-menus))
    (should (eq (lookup-key global-map
                            [menu-bar window glassmacs-focus-open-document])
                'glassmacs-focus-open-document))))

(ert-deftest glassmacs-recovery-tab-record-captures-document-view ()
  "A tab snapshot contains IDs and point, never arbitrary buffer objects."
  (let ((buffer (generate-new-buffer "glassmacs-recovery-tab-doc")))
    (unwind-protect
        (save-window-excursion
          (with-current-buffer buffer (insert "line one\nline two\n"))
          (set-window-buffer (selected-window) buffer)
          (set-window-point (selected-window) 6)
          (let ((record (glassmacs-recovery--tab-window-record
                         (selected-frame))))
            (should (listp record))
            (should (= (length (plist-get record :buffers)) 1))
            (should (stringp (car (plist-get record :buffers))))
            (should (equal (plist-get record :selected)
                           (car (plist-get record :buffers))))
            (should (= (plist-get (car (plist-get record :views)) :point) 6))))
      (kill-buffer buffer))))

(ert-deftest glassmacs-recovery-skips-malformed-tab-buffer-lists ()
  "Invalid tab fields cannot create blank frames during restoration."
  (let ((created 0))
    (cl-letf (((symbol-function 'display-graphic-p) (lambda (&rest _) t))
              ((symbol-function 'make-frame)
               (lambda (&rest _) (cl-incf created)
                 (error "Unexpected frame"))))
      (glassmacs-recovery--restore-window-layout
       '(:windows ((:tabs ((:buffers "invalid")
                           (:buffers (123)))
                    :width 90 :height 30))))
      (should (= created 0)))))

(ert-deftest glassmacs-recovery-snapshots-tabs-and-active-index ()
  "Recovery frame record captures an ordered tab list and active index."
  (let ((frame (selected-frame))
        (record '(:buffers ("one") :selected "one" :views nil)))
    (cl-letf (((symbol-function 'glassmacs-recovery--frame-tab-records)
               (lambda (_frame) (list record record)))
              ((symbol-function 'tab-bar-tabs-function)
               (lambda (_frame) '((name . "one") (name . "two")))))
      (let ((tab-bar-mode t))
        (let ((result (cl-find-if
                       (lambda (entry) (plist-member entry :tabs))
                       (glassmacs-recovery--open-window-records))))
          (should result)
          (should (= (length (plist-get result :tabs)) 2))
          (should (integerp (plist-get result :active-tab))))))))


(ert-deftest glassmacs-diagnostics-r-session-summary-empty ()
  "An empty registry produces a useful, non-sensitive summary."
  (cl-letf (((symbol-function 'glassmacs-sessions-live) (lambda () nil)))
    (should (equal (glassmacs-diagnostics-r-session-summary)
                   "R sessions: 0 live, 0 paused; commands: 0 running, 0 pending (0 held)\n"))))

(ert-deftest glassmacs-diagnostics-r-session-summary-counts ()
  "Summarize queues without exposing their command sources."
  (let* ((held (glassmacs-entry--make :state 'pending :held t :source "secret-command"))
         (waiting (glassmacs-entry--make :state 'pending :source "private-code"))
         (active (glassmacs-entry--make :state 'running :source "another-secret"))
         (session (glassmacs-session--make :id "R-test" :paused t
                                           :entries (list held waiting active))))
    (cl-letf (((symbol-function 'glassmacs-sessions-live)
               (lambda () (list session))))
      (let ((summary (glassmacs-diagnostics-r-session-summary)))
        (should (string-prefix-p
                 "R sessions: 1 live, 1 paused; commands: 1 running, 2 pending (1 held)\n"
                 summary))
        (should (string-match-p "Show R Queue" summary))
        (should-not (string-match-p "secret\\|private" summary))))))



(ert-deftest glassmacs-diagnostics-r-health-rows-are-session-scoped ()
  "Health rows show independent queues but never their command contents."
  (let* ((held (glassmacs-entry--make :state 'pending :held t :source "private-one"))
         (running (glassmacs-entry--make :state 'running :source "private-two"))
         (waiting (glassmacs-entry--make :state 'pending :source "private-three"))
         (first (glassmacs-session--make :id "R-1" :paused t
                                        :pause-reason "sensitive pause text"
                                        :entries (list held running)))
         (second (glassmacs-session--make :id "R-2" :entries (list waiting))))
    (cl-letf (((symbol-function 'glassmacs-sessions-live)
               (lambda () (list first second)))
              ((symbol-function 'glassmacs-sessions-ready-p)
               (lambda (_session) t)))
      (let ((rows (glassmacs-diagnostics-r-session-rows)))
        (should (equal (mapcar #'car rows) '("R-1" "R-2")))
        (should (equal (append (cadar rows) nil)
                       '("R-1 @ local" "running" "paused" "1" "1" "")))
        (should (equal (append (cadadr rows) nil)
                       '("R-2 @ local" "idle" "active" "1" "0" "")))
        (should-not (string-match-p "private\\|sensitive" (prin1-to-string rows)))))))

(ert-deftest glassmacs-diagnostics-r-health-queue-navigation ()
  "RET targets the selected session without changing its queue."
  (require 'glassmacs-r-queue)
  (let* ((session (glassmacs-session--make :id "R-health-test"))
         (selected nil))
    (cl-letf (((symbol-function 'glassmacs-sessions-live)
               (lambda () (list session)))
              ((symbol-function 'glassmacs-sessions-find)
               (lambda (id) (and (equal id "R-health-test") session)))
              ((symbol-function 'glassmacs-r-show-queue)
               (lambda (value) (setq selected value))))
      (with-temp-buffer
        (glassmacs-diagnostics-r-sessions-mode)
        (glassmacs-diagnostics-r-session-refresh)
        (goto-char (text-property-not-all (point-min) (point-max)
                                         'tabulated-list-id nil))
        (glassmacs-diagnostics-r-session-open-queue)
        (should (eq selected session))))))

(ert-deftest glassmacs-r-manager-links-exact-selected-session-to-origin ()
  (let* ((source (generate-new-buffer " *R manager source*"))
         (session (glassmacs-session--make :id "R-manager-test"))
         linked)
    (unwind-protect
        (cl-letf (((symbol-function 'glassmacs-sessions-live) (lambda () (list session)))
                  ((symbol-function 'glassmacs-sessions-find)
                   (lambda (id) (and (equal id "R-manager-test") session)))
                  ((symbol-function 'glassmacs-r-select-session)
                   (lambda (id) (setq linked (list (current-buffer) id)))))
          (with-current-buffer source (setq buffer-file-name "/tmp/source.R"))
          (with-temp-buffer
            (glassmacs-diagnostics-r-sessions-mode)
            (setq glassmacs-diagnostics-r-session-source source)
            (glassmacs-diagnostics-r-session-refresh)
            (goto-char (text-property-not-all (point-min) (point-max)
                                             'tabulated-list-id nil))
            (glassmacs-diagnostics-r-session-link-source)
            (should (equal linked (list source "R-manager-test")))
            (kill-buffer source)
            (goto-char (text-property-not-all (point-min) (point-max)
                                             'tabulated-list-id nil))
            (should-error (glassmacs-diagnostics-r-session-link-source) :type 'user-error)))
      (when (buffer-live-p source) (kill-buffer source)))))

(ert-deftest glassmacs-r-manager-shows-locations-and-buttons-use-row-identity ()
  (require 'tramp)
  (let* ((source (generate-new-buffer " *R manager remote source*"))
         (first (glassmacs-session--make :id "R-first" :directory "/local/console/"))
         (second (glassmacs-session--make :id "R-second"
                                        :directory "/ssh:console-host:/work/"))
         (sessions (list first second))
         selected)
    (unwind-protect
        (cl-letf (((symbol-function 'glassmacs-sessions-live) (lambda () sessions))
                  ((symbol-function 'glassmacs-sessions-find)
                   (lambda (id) (cl-find id sessions :key #'glassmacs-session-id :test #'equal)))
                  ((symbol-function 'glassmacs-r-show-queue)
                   (lambda (session) (setq selected session)))
                  ((symbol-function 'tramp-maybe-open-connection)
                   (lambda (&rest _) (error "Unexpected remote connection"))))
          (with-current-buffer source
            (setq buffer-file-name "/ssh:source-host:/project/source.R")
            (setq-local glassmacs-r-target-session "R-second"))
          (with-temp-buffer
            (glassmacs-diagnostics-r-sessions-mode)
            (setq glassmacs-diagnostics-r-session-source source)
            (glassmacs-diagnostics-r-session-refresh)
            (goto-char (point-min))
            (should (search-forward "Document host: /ssh:source-host:" nil t))
            (should (search-forward "Document directory: /ssh:source-host:/project/" nil t))
            (should (search-forward "Linked R target: R-second" nil t))
            (should (search-forward "Console directory: /local/console/" nil t))
            (should (search-forward "R-second" nil t))
            (should (search-forward "Console host: /ssh:console-host:" nil t))
            (should (search-forward "Console directory: /ssh:console-host:/work/" nil t))
            (search-forward "[Queue]")
            (let ((button (button-at (1- (point)))))
              (goto-char (text-property-not-all (point-min) (point-max)
                                               'tabulated-list-id nil))
              (button-activate button))
            (should (eq selected second))
            (revert-buffer)
            (goto-char (point-min))
            (should (search-forward "[Queue]" nil t))))
      (when (buffer-live-p source) (kill-buffer source)))))


(ert-deftest glassmacs-preferences-group-frame-requires-exact-identity ()
  "A different or repurposed Customize frame must not be reused."
  (save-window-excursion
    (let* ((frame (selected-frame))
           (custom (generate-new-buffer " *glassmacs-customize-identity*"))
           (ordinary (generate-new-buffer " *glassmacs-other-identity*")))
      (unwind-protect
          (progn
            (with-current-buffer custom (setq major-mode 'Custom-mode))
            (delete-other-windows)
            (switch-to-buffer custom)
            (cl-letf (((symbol-function 'frame-list) (lambda () (list frame)))
                      ((symbol-function 'frame-visible-p) (lambda (_) t))
                      ((symbol-function 'frame-parameter)
                       (lambda (_ name)
                         (when (eq name 'glassmacs-customize-group)
                           'glassmacs-frames))))
              (should (eq (glassmacs--preferences-group-frame
                           'glassmacs-frames) frame))
              (should-not (glassmacs--preferences-group-frame
                           'glassmacs-sessions))
              (switch-to-buffer ordinary)
              (should-not (glassmacs--preferences-group-frame
                           'glassmacs-frames))))
        (kill-buffer custom)
        (kill-buffer ordinary)))))

(ert-deftest glassmacs-focus-hidden-tab-restores-selection-after-switch-error ()
  "An inactive-tab navigation failure must not strand the user in another tab."
  (let ((tab-bar-mode t)
        (tab-bar-tabs-function (lambda (_frame) '(one two three)))
        (current 2)
        (buffer (generate-new-buffer " *glassmacs-failing-tab*")))
    (unwind-protect
        (cl-letf (((symbol-function 'tab-bar--current-tab-index)
                   (lambda () (1- current)))
                  ((symbol-function 'tab-bar-select-tab)
                   (lambda (index)
                     (if (= index 3)
                         (error "Stale tab snapshot")
                       (setq current index))))
                  ((symbol-function 'get-buffer-window)
                   (lambda (&rest _) nil)))
          (should-not (glassmacs--focus-buffer-in-existing-tab
                       buffer (selected-frame)))
          (should (= current 2)))
      (kill-buffer buffer))))

(ert-deftest glassmacs-focus-hidden-tab-does-not-mask-real-match ()
  "Successful tab navigation must retain the selected destination."
  (let ((tab-bar-mode t)
        (tab-bar-tabs-function (lambda (_frame) '(one two)))
        (current 1)
        (buffer (window-buffer (selected-window))))
    (cl-letf (((symbol-function 'tab-bar--current-tab-index)
               (lambda () (1- current)))
              ((symbol-function 'tab-bar-select-tab)
               (lambda (index) (setq current index)))
              ((symbol-function 'get-buffer-window)
               (lambda (_buffer _frame)
                 (and (= current 2) (selected-window))))
              ((symbol-function 'select-frame-set-input-focus) #'ignore))
      (should (eq (glassmacs--focus-buffer-in-existing-tab
                   buffer (selected-frame))
                  (selected-window)))
      (should (= current 2)))))

(ert-deftest glassmacs-frame-tab-close-inventory-fails-closed-on-stale-tab ()
  "No partial buffer inventory can authorize a frame close."
  (let ((current 2)
        (tab-bar-mode t)
        (tab-bar-tabs-function (lambda (_frame) '(one two three)))
        (frame (selected-frame)))
    (cl-letf (((symbol-function 'glassmacs--frame-has-hidden-tabs-p)
               (lambda (_frame) t))
              ((symbol-function 'tab-bar--current-tab-index)
               (lambda () (1- current)))
              ((symbol-function 'tab-bar-select-tab)
               (lambda (index)
                 (if (= index 3)
                     (error "Tab disappeared")
                   (setq current index))))
              ((symbol-function 'window-list)
               (lambda (&rest _) (list (selected-window)))))
      (should-error (glassmacs--frame-tab-buffers frame)
                    :type 'user-error)
      (should (= current 2)))))

(ert-deftest glassmacs-frame-tab-close-aborts-when-restoration-fails ()
  "Close review cannot proceed when tab selection was not restored."
  (let ((current 2)
        (tab-bar-mode t)
        (tab-bar-tabs-function (lambda (_frame) '(one two)))
        (frame (selected-frame)))
    (cl-letf (((symbol-function 'glassmacs--frame-has-hidden-tabs-p)
               (lambda (_frame) t))
              ((symbol-function 'tab-bar--current-tab-index)
               (lambda () (1- current)))
              ((symbol-function 'tab-bar-select-tab)
               (lambda (index)
                 (if (= index 2)
                     (error "Original tab cannot be restored")
                   (setq current index))))
              ((symbol-function 'window-list)
               (lambda (&rest _) (list (selected-window)))))
      (should-error (glassmacs--frame-tab-buffers frame)
                    :type 'user-error))))

(ert-deftest glassmacs-frame-close-scan-error-precedes-save-or-terminate ()
  "Failed tab enumeration must abort before asking to discard or end R."
  (let ((frame (selected-frame))
        (tab-bar-mode t)
        (reviewed nil)
        (terminated nil))
    (cl-letf (((symbol-function 'glassmacs--frame-has-hidden-tabs-p)
               (lambda (_frame) t))
              ((symbol-function 'glassmacs--frame-tab-buffers)
               (lambda (_frame) (user-error "Tab scan incomplete")))
              ((symbol-function 'glassmacs--review-frame-tab-buffers)
               (lambda (&rest _) (setq reviewed t)))
              ((symbol-function 'glassmacs--terminate-consoles)
               (lambda (&rest _) (setq terminated t))))
      (should-error (glassmacs-close-frame-documents frame)
                    :type 'user-error)
      (should-not reviewed)
      (should-not terminated))))

(ert-deftest glassmacs-inactive-tab-ownership-scan-failure-protects-document ()
  "A broken tab enumeration must not authorize killing a shared document."
  (let ((frame (selected-frame))
        (tab-bar-mode t)
        (tab-bar-tabs-function (lambda (_frame) '(one two three)))
        (current 2)
        (buffer (generate-new-buffer " *glassmacs-protected-tab-document*")))
    (unwind-protect
        (cl-letf (((symbol-function 'glassmacs--frame-has-hidden-tabs-p)
                   (lambda (_frame) t))
                  ((symbol-function 'tab-bar--current-tab-index)
                   (lambda () (1- current)))
                  ((symbol-function 'tab-bar-select-tab)
                   (lambda (index)
                     (if (= index 3) (error "Tab changed")
                       (setq current index))))
                  ((symbol-function 'get-buffer-window)
                   (lambda (&rest _) nil)))
          (should (glassmacs--buffer-in-inactive-tab-p buffer frame))
          (should (= current 2)))
      (kill-buffer buffer))))

(ert-deftest glassmacs-inactive-tab-ownership-no-match-is-not-protected ()
  "An exhaustive healthy scan returns nil for a truly absent view."
  (let ((frame (selected-frame))
        (tab-bar-mode t)
        (tab-bar-tabs-function (lambda (_frame) '(one two)))
        (current 1)
        (buffer (generate-new-buffer " *glassmacs-absent-tab-document*")))
    (unwind-protect
        (cl-letf (((symbol-function 'glassmacs--frame-has-hidden-tabs-p)
                   (lambda (_frame) t))
                  ((symbol-function 'tab-bar--current-tab-index)
                   (lambda () (1- current)))
                  ((symbol-function 'tab-bar-select-tab)
                   (lambda (index) (setq current index)))
                  ((symbol-function 'get-buffer-window)
                   (lambda (&rest _) nil)))
          (should-not (glassmacs--buffer-in-inactive-tab-p buffer frame))
          (should (= current 1)))
      (kill-buffer buffer))))

(ert-deftest glassmacs-inactive-tab-ownership-matched-view-is-protected ()
  "A healthy scan finds the buffer even though its tab is inactive."
  (let ((frame (selected-frame))
        (tab-bar-mode t)
        (tab-bar-tabs-function (lambda (_frame) '(one two)))
        (current 1)
        (buffer (generate-new-buffer " *glassmacs-matched-tab-document*")))
    (unwind-protect
        (cl-letf (((symbol-function 'glassmacs--frame-has-hidden-tabs-p)
                   (lambda (_frame) t))
                  ((symbol-function 'tab-bar--current-tab-index)
                   (lambda () (1- current)))
                  ((symbol-function 'tab-bar-select-tab)
                   (lambda (index) (setq current index)))
                  ((symbol-function 'get-buffer-window)
                   (lambda (_buffer _frame)
                     (and (= current 2) (selected-window)))))
          (should (glassmacs--buffer-in-inactive-tab-p buffer frame))
          (should (= current 1)))
      (kill-buffer buffer))))

(ert-deftest glassmacs-close-review-does-not-skip-failed-inactive-tab-scan ()
  "Failed inactive-tab scans protect document views even without a pre-scan hit."
  (let ((frame (selected-frame))
        (buffer (generate-new-buffer " *glassmacs-close-ownership-failure*"))
        (scanned nil))
    (unwind-protect
        (cl-letf (((symbol-function 'get-buffer-window-list)
                   (lambda (&rest _) nil))
                  ((symbol-function 'frame-list)
                   (lambda () (list frame)))
                  ((symbol-function 'glassmacs--frame-has-hidden-tabs-p)
                   (lambda (_frame) t))
                  ((symbol-function 'glassmacs--frame-tab-buffers)
                   (lambda (&rest _) (ert-fail "Unsafe pre-scan was called")))
                  ((symbol-function 'glassmacs--buffer-in-inactive-tab-p)
                   (lambda (candidate other)
                     (setq scanned (and (eq candidate buffer) (eq other frame)))
                     t)))
          (should (glassmacs--buffer-shown-elsewhere-p
                   buffer (list (selected-window))))
          (should scanned))
      (kill-buffer buffer))))

(ert-deftest glassmacs-close-review-healthy-inactive-tab-miss-is-not-owned ()
  "A conclusive absence does not force all close reviews to cancel."
  (let ((frame (selected-frame))
        (buffer (generate-new-buffer " *glassmacs-close-ownership-absent*")))
    (unwind-protect
        (cl-letf (((symbol-function 'get-buffer-window-list)
                   (lambda (&rest _) nil))
                  ((symbol-function 'frame-list)
                   (lambda () (list frame)))
                  ((symbol-function 'glassmacs--frame-has-hidden-tabs-p)
                   (lambda (_frame) t))
                  ((symbol-function 'glassmacs--buffer-in-inactive-tab-p)
                   (lambda (_buffer _frame) nil)))
          (should-not (glassmacs--buffer-shown-elsewhere-p
                       buffer (list (selected-window)))))
      (kill-buffer buffer))))

(ert-deftest glassmacs-close-review-other-visible-view-still-protects ()
  "The existing visible-view protection remains the first decision."
  (save-window-excursion
    (delete-other-windows)
    (let ((buffer (generate-new-buffer " *glassmacs-close-multi-view*")))
      (unwind-protect
          (progn
            (switch-to-buffer buffer)
            (let ((left (selected-window))
                  (right (split-window-right)))
              (set-window-buffer right buffer)
              (cl-letf (((symbol-function 'glassmacs--buffer-in-inactive-tab-p)
                         (lambda (&rest _) (ert-fail "Unnecessary tab scan"))))
                (should (glassmacs--buffer-shown-elsewhere-p
                         buffer (list left))))))
        (kill-buffer buffer)))))

(ert-deftest glassmacs-focus-hidden-tab-restores-after-focus-error ()
  "Finding a buffer is not success if focusing its window fails."
  (let ((tab-bar-mode t)
        (tab-bar-tabs-function (lambda (_frame) '(one two)))
        (current 1)
        (buffer (window-buffer (selected-window))))
    (cl-letf (((symbol-function 'tab-bar--current-tab-index)
               (lambda () (1- current)))
              ((symbol-function 'tab-bar-select-tab)
               (lambda (index) (setq current index)))
              ((symbol-function 'get-buffer-window)
               (lambda (&rest _)
                 (and (= current 2) (selected-window))))
              ((symbol-function 'select-frame-set-input-focus)
               (lambda (&rest _) (error "Focus failed"))))
      (should-not (glassmacs--focus-buffer-in-existing-tab
                   buffer (selected-frame)))
      (should (= current 1)))))

(ert-deftest glassmacs-build-capabilities-reports-observations ()
  (require 'glassmacs-diagnostics)
  (let ((before (bound-and-true-p native-comp-jit-compilation)))
    (let ((report (glassmacs-build-capabilities)))
      (should (equal (alist-get 'emacs-version report) emacs-version))
      (should (member (alist-get 'native-compilation report)
                      '("available" "unavailable" "probe-error")))
      (should (equal (alist-get 'native-jit report)
                     (if before "enabled" "disabled")))
      (should (equal before (bound-and-true-p native-comp-jit-compilation)))
      (should (listp (alist-get 'build-features report))))))

(ert-deftest glassmacs-build-capabilities-json-roundtrip ()
  (require 'glassmacs-diagnostics)
  (require 'json)
  (let* ((report (json-parse-string (glassmacs-build-capabilities-json)
                                    :object-type 'alist :array-type 'list)))
    (should (equal (alist-get 'emacs-version report) emacs-version))
    (should (listp (alist-get 'build-features report)))
    (should-not (assq 'environment report))
    (should-not (assq 'native-comp-eln-load-path report))))

(ert-deftest glassmacs-build-capabilities-probe-failure-is-not-availability ()
  (require 'glassmacs-diagnostics)
  (cl-letf (((symbol-function 'native-comp-available-p)
             (lambda () (error "probe failed"))))
    (should (equal (alist-get 'native-compilation (glassmacs-build-capabilities))
                   "probe-error"))))
