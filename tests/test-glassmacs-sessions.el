;;; test-glassmacs-sessions.el --- Session/queue ERT tests -*- lexical-binding: t; -*-

(require 'ert)
(require 'cl-lib)
(require 'glassmacs-sessions)

(defvar gs-test--sent nil)
(defvar gs-test--fail-send nil)
(defvar gs-test--procs nil)
(defvar ess-process-name-list)
(defvar inferior-ess-primary-prompt)
(defvar inferior-ess-secondary-prompt)

(defmacro gs-test--with-env (&rest body)
  "Run BODY with fresh state and mocked sending."
  `(let ((glassmacs-sessions--list nil)
         (glassmacs-sessions--counter 0)
         (glassmacs-sessions--entry-counter 0)
         (glassmacs-sessions--history nil)
         (glassmacs-sessions--timer nil)
         (gs-test--sent nil)
         (gs-test--fail-send nil)
         (ess-process-name-list nil)
         (gs-test--procs nil))
     (cl-letf (((symbol-function 'glassmacs-sessions--dispatch)
                (lambda (process entry)
                  (when gs-test--fail-send (error "send failed"))
                  (push (cons process (glassmacs-entry-source entry)) gs-test--sent)
                  (process-put process 'busy t)))
               ((symbol-function 'glassmacs-sessions--submission-result)
                (lambda (entry)
                  (let ((process (glassmacs-session-process
                                  (glassmacs-sessions-find
                                   (glassmacs-entry-session-id entry)))))
                    (unless (process-get process 'busy) 'completed)))))
       (unwind-protect (progn ,@body)
         (glassmacs-sessions--cancel-timer)
         (mapc #'delete-process gs-test--procs)))))

(defun gs-test--proc (name)
  (let ((p (make-process :name name :command '("cat") :connection-type 'pipe
                         :noquery t)))
    (push p gs-test--procs)
    p))

(defmacro gs-test--confirming (answer &rest body)
  `(cl-letf (((symbol-function 'glassmacs-queue--ask)
              (lambda (_entries _action) ,answer)))
     ,@body))

(defun gs-test--finish-running (process)
  (process-put process 'busy nil))

(defun gs-test--filter-output (process string &optional primary-end secondary-prompt)
  "Run Glassmacs' preoutput filter for STRING and insert its result."
  (process-put process 'busy (not primary-end))
  (process-put process 'sec-prompt secondary-prompt)
  (with-current-buffer (process-buffer process)
    (let ((filtered (glassmacs-r--filter-output string)))
      (goto-char (process-mark process))
      (insert filtered)
      (set-marker (process-mark process) (point))
      filtered)))

(defun gs-test--console (name)
  "Create a fake ESS-like console process and its buffer."
  (let ((buffer (generate-new-buffer (format " *%s*" name)))
        process)
    (with-current-buffer buffer
      (comint-mode)
      (setq-local inferior-ess-primary-prompt "> "
                  inferior-ess-secondary-prompt "+ ")
      (glassmacs-r--configure-output-protection))
    (setq process (gs-test--proc name))
    (set-process-buffer process buffer)
    (cons process buffer)))


(ert-deftest glassmacs-r-help-display-checks-view-suitability ()
  "ESS help reuse requires a suitable view on the configured side."
  (save-window-excursion
    (let ((buffer (generate-new-buffer "*R Help Suitability*"))
          (glassmacs-r-help-placement 'side-right)
          (checks 0))
      (unwind-protect
          (progn
            (delete-other-windows)
            (let ((side (display-buffer-in-side-window
                         buffer '((side . right) (slot . 0)))))
              (cl-letf (((symbol-function 'glassmacs-presentation-view-suitable-p)
                         (lambda (&rest _) (cl-incf checks) t)))
                (should (eq (glassmacs-r--display-help buffer nil) side))
                (should (= checks 1)))
              ;; An unsuitable side view is not reused implicitly.
              (cl-letf (((symbol-function 'glassmacs-presentation-view-suitable-p)
                         (lambda (&rest _) nil)))
                (should (window-live-p
                         (glassmacs-r--display-help buffer nil))))))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest glassmacs-r-help-side-policy-ignores-ordinary-view ()
  "A Help view in an ordinary window is not reused under a side policy."
  (save-window-excursion
    (let ((buffer (generate-new-buffer "*R Help Ordinary*"))
          (glassmacs-r-help-placement 'side-right))
      (unwind-protect
          (progn
            (delete-other-windows)
            (switch-to-buffer buffer)
            (let ((window (glassmacs-r--display-help buffer nil)))
              (should-not (eq window (selected-window)))
              (should (eq (window-parameter window 'window-side) 'right))))
        (when (buffer-live-p buffer) (kill-buffer buffer))))))

(ert-deftest glassmacs-r-console-display-checks-view-suitability ()
  "An existing console view is reused only when policy deems it suitable."
  (save-window-excursion
    (let ((console (generate-new-buffer " *glassmacs-console-suitability*"))
          (glassmacs-r-console-placement 'current-window)
          (checked nil))
      (unwind-protect
          (progn
            (delete-other-windows)
            (switch-to-buffer console)
            (cl-letf (((symbol-function 'glassmacs-presentation-view-suitable-p)
                       (lambda (window buffer intent placement &optional _destination)
                         (setq checked (list window buffer intent placement))
                         t))
                      ((symbol-function 'select-frame-set-input-focus) #'ignore))
              (glassmacs-r-display-console console))
            (should (eq (nth 1 checked) console))
            (should (eq (nth 2 checked) 'focus))
            (should (eq (nth 3 checked) 'reuse-current)))
        (when (buffer-live-p console) (kill-buffer console))))))

(ert-deftest glassmacs-r-source-target-prompts-with-one-console-and-persists ()
  (with-temp-buffer
    (let* ((session (glassmacs-session--make :id "r-1" :state 'ready))
           (prompts 0)
           (glassmacs-sessions--list (list session))
           (glassmacs-r-target-session nil))
      (cl-letf (((symbol-function 'glassmacs-sessions-refresh)
                 (lambda () (list session)))
                ((symbol-function 'glassmacs-sessions-live)
                 (lambda () (list session)))
                ((symbol-function 'glassmacs-sessions--prompt)
                 (lambda (_live) (cl-incf prompts) session)))
        (should (eq (glassmacs-r-resolve-source-target) session))
        (should (equal glassmacs-r-target-session "r-1"))
        (should (= prompts 1))
        (should (eq (glassmacs-r-resolve-source-target) session))
        (should (= prompts 1))))))

(ert-deftest glassmacs-r-source-target-cancel-does-not-link ()
  (with-temp-buffer
    (let ((session (glassmacs-session--make :id "r-1" :state 'ready))
          (glassmacs-r-target-session nil))
      (cl-letf (((symbol-function 'glassmacs-sessions-refresh) #'ignore)
                ((symbol-function 'glassmacs-sessions-live)
                 (lambda () (list session)))
                ((symbol-function 'glassmacs-sessions--prompt)
                 (lambda (_live) (signal 'quit nil))))
        (should (eq (condition-case nil
                        (progn (glassmacs-r-resolve-source-target) 'returned)
                      (quit 'cancelled))
                    'cancelled))
        (should-not glassmacs-r-target-session)))))

(ert-deftest glassmacs-r-source-target-stale-link-never-falls-back ()
  (with-temp-buffer
    (let ((glassmacs-r-target-session "dead")
          (session (glassmacs-session--make :id "r-new" :state 'ready))
          (glassmacs-sessions--list nil)
          (prompts 0))
      (cl-letf (((symbol-function 'glassmacs-sessions-refresh) #'ignore)
                ((symbol-function 'glassmacs-sessions-live)
                 (lambda () (list session)))
                ((symbol-function 'glassmacs-sessions--prompt)
                 (lambda (_live) (cl-incf prompts) session)))
        (should-error (glassmacs-r-resolve-source-target) :type 'user-error)
        (should (= prompts 0))
        (should (equal glassmacs-r-target-session "dead"))))))

(ert-deftest glassmacs-r-source-target-requires-existing-console ()
  (with-temp-buffer
    (let ((glassmacs-r-target-session nil))
      (cl-letf (((symbol-function 'glassmacs-sessions-refresh) #'ignore)
                ((symbol-function 'glassmacs-sessions-live) #'ignore))
        (should-error (glassmacs-r-resolve-source-target) :type 'user-error)
        (should-not glassmacs-r-target-session)))))

(ert-deftest glassmacs-r-source-target-multiple-consoles-selects-explicitly ()
  (with-temp-buffer
    (let* ((first (glassmacs-session--make :id "r-first" :state 'ready))
           (second (glassmacs-session--make :id "r-second" :state 'ready))
           (glassmacs-sessions--list (list first second))
           (glassmacs-r-target-session nil)
           (prompts 0))
      (cl-letf (((symbol-function 'glassmacs-sessions-refresh) #'ignore)
                ((symbol-function 'glassmacs-sessions-live)
                 (lambda () (list first second)))
                ((symbol-function 'glassmacs-sessions--prompt)
                 (lambda (_live) (cl-incf prompts) second)))
        (should (eq (glassmacs-r-resolve-source-target) second))
        (should (equal glassmacs-r-target-session "r-second"))
        (should (= prompts 1))
        (should (eq (glassmacs-r-resolve-source-target) second))
        (should (= prompts 1))))))

(ert-deftest glassmacs-r-source-target-indirect-buffer-links-base-document ()
  (let ((base (generate-new-buffer " *glassmacs-r-target-base*"))
        indirect)
    (unwind-protect
        (progn
          (setq indirect (make-indirect-buffer base " *glassmacs-r-target-chunk*" t))
          (let* ((session (glassmacs-session--make :id "r-chunk" :state 'ready))
                 (glassmacs-sessions--list (list session)))
            (cl-letf (((symbol-function 'glassmacs-sessions-refresh) #'ignore)
                      ((symbol-function 'glassmacs-sessions-live)
                       (lambda () (list session)))
                      ((symbol-function 'glassmacs-sessions--prompt)
                       (lambda (_live) session)))
              (with-current-buffer indirect
                (should (eq (glassmacs-r-resolve-source-target) session))
                (should (equal glassmacs-r-target-session "r-chunk")))
              (with-current-buffer base
                (should (equal glassmacs-r-target-session "r-chunk"))))))
      (when (buffer-live-p indirect) (kill-buffer indirect))
      (when (buffer-live-p base) (kill-buffer base)))))

(ert-deftest glassmacs-sessions-identity-and-registration ()
  (gs-test--with-env
   (let* ((a (gs-test--proc "R")) (b (gs-test--proc "R:2"))
          (sa (glassmacs-sessions-register a))
          (sb (glassmacs-sessions-register b)))
     (should (equal (glassmacs-session-id sa) "R-1"))
     (should (equal (glassmacs-session-id sb) "R-2"))
     (should (eq sa (glassmacs-sessions-register a)))
     (should (eq (glassmacs-sessions-find b) sb))
     (should (= 2 (length (glassmacs-sessions-live)))))))

(ert-deftest glassmacs-sessions-discovers-ess-processes ()
  (gs-test--with-env
   (let ((a (gs-test--proc "R")))
     (setq ess-process-name-list (list (list (process-name a))))
     (should (= 1 (length (glassmacs-sessions-refresh))))
     (should (eq a (glassmacs-session-process (car (glassmacs-sessions-live))))))))

(ert-deftest glassmacs-sessions-does-not-guess-among-several ()
  (gs-test--with-env
   (glassmacs-sessions-register (gs-test--proc "R"))
   (glassmacs-sessions-register (gs-test--proc "R:2"))
   (should-error (glassmacs-queue-submit "1+1") :type 'user-error)
   (should-not gs-test--sent)
   (with-temp-buffer
     (setq glassmacs-r-target-session "R-2")
     (let ((e (glassmacs-queue-submit "1+1")))
       (should (equal (glassmacs-entry-session-id e) "R-2"))
       (should (equal (process-name (car (car gs-test--sent))) "R:2"))))))

(ert-deftest glassmacs-sessions-missing-session-is-an-error ()
  (gs-test--with-env
   (should-error (glassmacs-queue-submit "1+1") :type 'user-error)
   (should-error (glassmacs-queue-submit "  \n") :type 'user-error)))

(ert-deftest glassmacs-queue-fifo-one-at-a-time-multiline-snapshot ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p))
          (text (propertize "f <- function(x) {\n  x + 1\n}" 'face 'bold))
          (e1 (glassmacs-queue-submit text))
          (e2 (glassmacs-queue-submit "f(2)"))
          (e3 (glassmacs-queue-submit "f(3)")))
     (should (equal (glassmacs-entry-source e1) "f <- function(x) {\n  x + 1\n}"))
     (should-not (text-properties-at 0 (glassmacs-entry-source e1)))
     ;; Multiline expression sent whole, once.
     (should (equal (mapcar #'cdr gs-test--sent) (list (glassmacs-entry-source e1))))
     (should (eq (glassmacs-entry-state e1) 'running))
     (should (equal (glassmacs-queue-pending s) (list e2 e3)))
     (glassmacs-sessions--pump s)       ; still busy: nothing new
     (should (= 1 (length gs-test--sent)))
     (gs-test--finish-running p)
     (glassmacs-sessions--pump s)
     (should (eq (glassmacs-entry-state e1) 'completed))
     (should (eq (glassmacs-entry-state e2) 'running))
     (gs-test--finish-running p)
     (glassmacs-sessions--pump s)
     (glassmacs-sessions--pump s)
     (should (equal (mapcar #'cdr (reverse gs-test--sent))
                    (list (glassmacs-entry-source e1) "f(2)" "f(3)"))))))

(ert-deftest glassmacs-queue-snapshot-immune-to-buffer-edits ()
  (gs-test--with-env
   (let ((p (gs-test--proc "R")))
     (process-put p 'busy t)
     (glassmacs-sessions-register p)
     (with-temp-buffer
       (insert "x <- 1")
       (let ((e (glassmacs-r-submit-region (point-min) (point-max))))
         (erase-buffer) (insert "x <- 2")
         (should (equal (glassmacs-entry-source e) "x <- 1")))))))

(ert-deftest glassmacs-queue-pause-resume ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p)))
     (glassmacs-queue-pause s)
     (let ((e (glassmacs-queue-submit "1")))
       (should (eq (glassmacs-entry-state e) 'pending))
       (should-not gs-test--sent)
       (glassmacs-queue-resume s)
       (should (eq (glassmacs-entry-state e) 'running))))))

(ert-deftest glassmacs-queue-waits-while-r-busy ()
  (gs-test--with-env
   (let ((p (gs-test--proc "R")))
     (process-put p 'busy t)
     (let ((e (glassmacs-queue-submit "1" (glassmacs-sessions-register p))))
       (should (eq (glassmacs-entry-state e) 'pending))))))

(ert-deftest glassmacs-queue-send-failure-keeps-command-and-pauses ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p))
          (gs-test--fail-send t)
          (e1 (glassmacs-queue-submit "a"))
          (e2 (glassmacs-queue-submit "b")))
     (should (eq (glassmacs-entry-state e1) 'failed))
     (should (equal (glassmacs-entry-source e1) "a"))
     (should (glassmacs-session-paused s))
     (should (eq (glassmacs-entry-state e2) 'pending))
     (should (equal (glassmacs-entry-reason e1) "send failed")))))

(ert-deftest glassmacs-queue-ignores-prompt-without-submission-result ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p))
          (e (glassmacs-queue-submit "f("))
          (later (glassmacs-queue-submit "later()")))
     (cl-letf (((symbol-function 'glassmacs-sessions--submission-result)
                (lambda (_) nil)))
       (process-put p 'busy nil)
       (process-put p 'sec-prompt t)
       (glassmacs-sessions--pump s)
       (should (eq (glassmacs-entry-state e) 'running))
       (should (eq (glassmacs-entry-state later) 'pending))
       (should (glassmacs-r--session-at-risk-p s))))))

;;; Removal safeguards

(ert-deftest glassmacs-queue-removal-rejected-without-confirmation ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p)))
     (glassmacs-queue-submit "run")
     (let ((e (glassmacs-queue-submit "later")))
       ;; Non-interactive default (no mock) keeps the command.
       (should-not (glassmacs-queue-remove (glassmacs-entry-id e)))
       (gs-test--confirming nil
         (should-not (glassmacs-queue-remove (glassmacs-entry-id e)))
         (should-not (glassmacs-queue-clear s)))
       (should (eq (glassmacs-entry-state e) 'pending))
       (should-not (cl-find :removed (glassmacs-sessions-history)
                            :key (lambda (h) (plist-get h :event))))))))

(ert-deftest glassmacs-queue-confirmed-removal-is-recorded ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p)))
     (glassmacs-queue-submit "run")
     (let ((a (glassmacs-queue-submit "set.seed(1)"))
           (b (glassmacs-queue-submit "rnorm(1)")))
       (gs-test--confirming t
         (should (equal (list b) (glassmacs-queue-remove (glassmacs-entry-id b)))))
       (should (eq (glassmacs-entry-state b) 'removed))
       (should (= 2 (glassmacs-entry-original-position b)))
       (should (equal (glassmacs-entry-source b) "rnorm(1)"))
       (should (equal (glassmacs-queue-pending s) (list a)))
       (should (memq b (glassmacs-session-entries s)))
       (let ((ev (cl-find :removed (glassmacs-sessions-history)
                          :key (lambda (h) (plist-get h :event)))))
         (should (equal (plist-get ev :entry) (glassmacs-entry-id b)))
         (should (= 2 (plist-get ev :position)))
         (should (equal (plist-get ev :source) "rnorm(1)"))
         (should (plist-get ev :time)))))))

(ert-deftest glassmacs-queue-bulk-removal-requires-confirmation ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p)))
     (glassmacs-queue-submit "run")
     (let* ((a (glassmacs-queue-submit "a")) (b (glassmacs-queue-submit "b"))
            (asked 0))
       (cl-letf (((symbol-function 'glassmacs-queue--ask)
                  (lambda (entries _) (cl-incf asked) (and (> asked 1) (= 2 (length entries))))))
         (should-not (glassmacs-queue-clear s))
         (should (equal (glassmacs-queue-pending s) (list a b)))
         (should (= 2 (length (glassmacs-queue-clear s)))))
       (should (= 2 asked))
       (should-not (glassmacs-queue-pending s))
       (should (equal '(1 2) (list (glassmacs-entry-original-position a)
                                   (glassmacs-entry-original-position b))))))))

(ert-deftest glassmacs-queue-removal-ignores-nonpending ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p))
          (running (glassmacs-queue-submit "run")))
     (gs-test--confirming t
       (should-error (glassmacs-queue-remove (glassmacs-entry-id running))
                     :type 'user-error)
       (should-not (glassmacs-queue-clear s)))
     (should (eq (glassmacs-entry-state running) 'running)))))

(ert-deftest glassmacs-queue-interrupt-is-distinct-from-removal ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p))
          (running (glassmacs-queue-submit "long()"))
          (next (glassmacs-queue-submit "next()")))
     (cl-letf (((symbol-function 'interrupt-process) #'ignore))
       (glassmacs-queue-interrupt s))
     (should (eq (glassmacs-entry-state running) 'uncertain))
     (should (eq (glassmacs-entry-state next) 'pending))
     (should (glassmacs-entry-held next))
     (should-not (cl-find :removed (glassmacs-sessions-history)
                          :key (lambda (h) (plist-get h :event)))))))

;;; Termination

(ert-deftest glassmacs-sessions-termination-preserves-records ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p))
          (running (glassmacs-queue-submit "a"))
          (pending (glassmacs-queue-submit "b")))
     (delete-process p)
     (glassmacs-sessions-refresh)
     (should (eq (glassmacs-session-state s) 'terminated))
     (should (eq (glassmacs-entry-state running) 'uncertain))
     (should (eq (glassmacs-entry-state pending) 'orphaned))
     (should (equal (glassmacs-entry-source pending) "b"))
     (should (memq pending (glassmacs-session-entries s)))
     (should-not (glassmacs-sessions-live))
     ;; No replay, no new submissions, no resume.
     (should-error (glassmacs-queue-resume s) :type 'user-error)
     (should-error (glassmacs-queue-submit "c" s) :type 'user-error)
     (glassmacs-sessions--pump s)
     (should (= 1 (length gs-test--sent)))
     (let ((events (mapcar (lambda (h) (plist-get h :event)) (glassmacs-sessions-history))))
       (should (memq :orphaned events))
       (should (memq :uncertain events))
       (should (memq :session-terminated events))))))

(ert-deftest glassmacs-sessions-orphaned-pending-cannot-be-removed-silently ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p)))
     (glassmacs-queue-submit "a")
     (let ((b (glassmacs-queue-submit "b")))
       (delete-process p)
       (glassmacs-sessions-refresh)
       (gs-test--confirming t
         (should-not (glassmacs-queue-clear s)))
       (should (eq (glassmacs-entry-state b) 'orphaned))))))

(ert-deftest glassmacs-sessions-timer-polls-without-blocking ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p))
          (e (glassmacs-queue-submit "a")))
     (should (timerp glassmacs-sessions--timer))
     (gs-test--finish-running p)
     (glassmacs-sessions--tick)
     (should (eq (glassmacs-entry-state e) 'completed))
     (should-not glassmacs-sessions--timer)
     (should (glassmacs-sessions-ready-p s)))))

(ert-deftest glassmacs-queue-remove-entries-confirms-once ()
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p)))
     (glassmacs-queue-submit "run")
     (let ((a (glassmacs-queue-submit "a")) (b (glassmacs-queue-submit "b"))
           (c (glassmacs-queue-submit "c")))
       (gs-test--confirming nil
         (should-not (glassmacs-queue-remove-entries
                      (list (glassmacs-entry-id a) (glassmacs-entry-id b)))))
       (should (equal (glassmacs-queue-pending s) (list a b c)))
       (gs-test--confirming t
         (should (= 2 (length (glassmacs-queue-remove-entries
                               (list (glassmacs-entry-id a) (glassmacs-entry-id c)))))))
       (should (equal (glassmacs-queue-pending s) (list b)))))))

(ert-deftest glassmacs-r-output-budget-preserves-prompts-and-recovers ()
  (gs-test--with-env
   (let* ((glassmacs-r-output-budget 8)
          (console (gs-test--console "glassmacs-output-boundary"))
          (process (car console))
          (buffer (cdr console)))
     (unwind-protect
         (with-current-buffer buffer
           (should (equal (gs-test--filter-output process "1234") "1234"))
           (should (equal (gs-test--filter-output process "56789")
                          (concat "5678" glassmacs-r-output-suppressed-marker)))
           (should glassmacs-r--output-suppressed)
           (should (equal (gs-test--filter-output process "reported > ") ""))
           (should glassmacs-r--output-suppressed)
           (should (equal (gs-test--filter-output process "ordinary > " t) ""))
           (should glassmacs-r--output-suppressed)
           (should (equal (gs-test--filter-output process "+ " nil t) "+ "))
           (should glassmacs-r--output-suppressed)
           (should (equal (gs-test--filter-output process ">" ) ""))
           (should glassmacs-r--output-suppressed)
           (should (equal (gs-test--filter-output process "> " t) "> "))
           (should-not glassmacs-r--output-suppressed)
           (should (= glassmacs-r--output-count 0))
           (should (equal (gs-test--filter-output process "é漢") "é漢"))
           (should (equal (gs-test--filter-output process "") "")))
       (kill-buffer buffer)))))

(ert-deftest glassmacs-r-output-multiple-primary-prompts-in-one-chunk ()
  (gs-test--with-env
   (let* ((glassmacs-r-output-budget 1)
         (console (gs-test--console "glassmacs-multiple-prompts"))
         (process (car console))
         (buffer (cdr console)))
     (unwind-protect
        (with-current-buffer buffer
          (should (string-match-p
                   (regexp-quote glassmacs-r-output-suppressed-marker)
                   (gs-test--filter-output process "overflow")))
          (should (equal (gs-test--filter-output process "> \n> " t) "> "))
          (should-not glassmacs-r--output-suppressed)
          (should (= glassmacs-r--output-count 0)))
       (kill-buffer buffer)))))

(ert-deftest glassmacs-r-output-suppression-preserves-continuation-prompt ()
  (gs-test--with-env
   (let* ((glassmacs-r-output-budget 1)
          (console (gs-test--console "glassmacs-continuation-boundary"))
          (process (car console))
          (buffer (cdr console)))
     (unwind-protect
         (with-current-buffer buffer
           (should (string-match-p
                    (regexp-quote glassmacs-r-output-suppressed-marker)
                    (gs-test--filter-output process "too much")))
           (should glassmacs-r--output-suppressed)
           (should (equal (gs-test--filter-output process "hidden+ ") ""))
           (should glassmacs-r--output-suppressed)
           (should (equal (gs-test--filter-output process "hidden> ") ""))
           (should glassmacs-r--output-suppressed)
           (should (equal (gs-test--filter-output process "> " t) "> "))
           (should-not glassmacs-r--output-suppressed))
       (kill-buffer buffer)))))

(ert-deftest glassmacs-r-output-boundary-honors-ess-primary-state ()
  (gs-test--with-env
   (let* ((glassmacs-r-output-budget 1)
          (console (gs-test--console "glassmacs-prompt-regexp"))
          (process (car console))
          (buffer (cdr console)))
     (unwind-protect
         (with-current-buffer buffer
           (setq-local inferior-ess-primary-prompt "\\(R>\\|>\\) "
                       inferior-ess-secondary-prompt "^\\(+\\) ")
           (should (string-match-p
                    (regexp-quote glassmacs-r-output-suppressed-marker)
                    (gs-test--filter-output process "too much")))
           (should (equal (gs-test--filter-output process "literal R> ") ""))
           (should glassmacs-r--output-suppressed)
           (should (equal (gs-test--filter-output process "R> " t) "R> "))
           (should-not glassmacs-r--output-suppressed))
       (kill-buffer buffer)))))

(ert-deftest glassmacs-r-output-boundary-honors-anchored-primary-regexp ()
  (gs-test--with-env
   (let* ((glassmacs-r-output-budget 1)
         (console (gs-test--console "glassmacs-anchored-prompt-regexp"))
         (process (car console))
         (buffer (cdr console)))
     (unwind-protect
        (with-current-buffer buffer
          (setq-local inferior-ess-primary-prompt "^\\(R>\\|>\\) $")
          (should (string-match-p
                   (regexp-quote glassmacs-r-output-suppressed-marker)
                   (gs-test--filter-output process "too much")))
          (should (equal
                   (gs-test--filter-output process "output\nR> " t)
                   "R> "))
          (should-not glassmacs-r--output-suppressed))
       (kill-buffer buffer)))))

(ert-deftest glassmacs-r-output-split-prompt-follows-ess-readiness ()
  (unless (locate-library "ess-inf")
    (ert-skip "ESS is not installed"))
  (require 'ess-inf)
  (gs-test--with-env
   (let* ((glassmacs-r-output-budget 1)
         (console (gs-test--console "glassmacs-split-prompt"))
         (process (car console))
         (buffer (cdr console)))
     (unwind-protect
        (with-current-buffer buffer
          (process-put process 'busy t)
          (should (string-match-p
                   (regexp-quote glassmacs-r-output-suppressed-marker)
                   (gs-test--filter-output process "large output")))
          (should-not (inferior-ess--set-status process ">"))
          (should (equal (gs-test--filter-output process ">") ""))
          (should-not (inferior-ess--set-status process " "))
          (should (equal (gs-test--filter-output process " ") ""))
          (should glassmacs-r--output-suppressed)
          (should (process-get process 'busy)))
       (kill-buffer buffer)))))

(ert-deftest glassmacs-r-output-flood-hides-error-text-but-keeps-recovery-prompt ()
  (gs-test--with-env
   (let* ((glassmacs-r-output-budget 4)
         (console (gs-test--console "glassmacs-error-output"))
         (process (car console))
         (buffer (cdr console)))
     (unwind-protect
        (with-current-buffer buffer
          (should (equal (gs-test--filter-output process "warn") "warn"))
          (should (string-match-p
                   (regexp-quote glassmacs-r-output-suppressed-marker)
                   (gs-test--filter-output process "ing: error")))
          (should (equal (gs-test--filter-output process "> " t) "> "))
          (should-not glassmacs-r--output-suppressed)
          (should (= glassmacs-r--output-count 0)))
       (kill-buffer buffer)))))

(ert-deftest glassmacs-r-output-buffer-retention-is-bounded-by-lines ()
  (gs-test--with-env
   (let* ((glassmacs-r-output-buffer-maximum-lines 4)
          (console (gs-test--console "glassmacs-output-retention"))
          (process (car console))
          (buffer (cdr console)))
     (unwind-protect
         (with-current-buffer buffer
           (should (= comint-buffer-maximum-size 4))
           (should (memq #'comint-truncate-buffer
                         comint-output-filter-functions)))
       (kill-buffer buffer)))))

(ert-deftest glassmacs-r-stop-output-does-not-stop-r ()
  (gs-test--with-env
   (let* ((console (gs-test--console "glassmacs-output-test"))
          (process (car console))
          (buffer (cdr console))
          (session (glassmacs-sessions-register process)))
     (unwind-protect
         (progn
           (process-put process 'busy t)
           (with-current-buffer buffer
             (glassmacs-r-stop-displaying-output session)
             (should (string-prefix-p glassmacs-r-output-suppressed-marker
                                      (gs-test--filter-output process "discarded")))
             (should glassmacs-r--output-suppressed))
           (should (process-live-p process))
           (should (process-get process 'busy))
           (with-current-buffer buffer
             (should (equal (gs-test--filter-output process "> " t) "> "))
             (should-not glassmacs-r--output-suppressed)))
       (kill-buffer buffer)))))

(ert-deftest glassmacs-r-interrupt-during-suppression-keeps-pending-work ()
  (gs-test--with-env
   (let* ((console (gs-test--console "glassmacs-interrupt-output"))
          (process (car console))
          (buffer (cdr console))
          (session (glassmacs-sessions-register process))
          (interrupted nil))
     (unwind-protect
         (progn
           (let ((running (glassmacs-queue-submit "running()" session))
                 (pending (glassmacs-queue-submit "later()" session)))
             (with-current-buffer buffer
               (glassmacs-r-stop-displaying-output session)
               (should glassmacs-r--output-suppressed))
             (cl-letf (((symbol-function 'interrupt-process)
                        (lambda (proc) (setq interrupted proc))))
               (glassmacs-r-interrupt session))
             (should (eq interrupted process))
             (should (eq (glassmacs-entry-state running) 'uncertain))
             (should (eq (glassmacs-entry-state pending) 'pending))
             (should (glassmacs-entry-held pending))
             (with-current-buffer buffer
               (should (equal (gs-test--filter-output process "> " t)
                              (concat glassmacs-r-output-suppressed-marker "> ")))
               (should-not glassmacs-r--output-suppressed))
             (glassmacs-sessions--tick)
             (should (eq (glassmacs-entry-state pending) 'pending))
             (should (= 1 (length gs-test--sent)))))
       (kill-buffer buffer)))))

(ert-deftest glassmacs-r-output-states-are-independent-across-sessions ()
  (gs-test--with-env
   (let* ((glassmacs-r-output-budget 3)
          (first (gs-test--console "glassmacs-output-a"))
          (second (gs-test--console "glassmacs-output-b"))
          (process-a (car first))
          (buffer-a (cdr first))
          (process-b (car second))
          (buffer-b (cdr second)))
     (unwind-protect
         (progn
           (with-current-buffer buffer-a
             (should (string-match-p
                      (regexp-quote glassmacs-r-output-suppressed-marker)
                      (gs-test--filter-output process-a "too much")))
             (should glassmacs-r--output-suppressed))
           (with-current-buffer buffer-b
             (should-not glassmacs-r--output-suppressed)
             (should (equal (gs-test--filter-output process-b "ok") "ok"))
             (should (equal (gs-test--filter-output process-b "> " t) "> "))
             (should-not glassmacs-r--output-suppressed))
           (with-current-buffer buffer-a
             (should glassmacs-r--output-suppressed)
             (should (equal (gs-test--filter-output process-a "> " t) "> "))
             (should-not glassmacs-r--output-suppressed)))
       (kill-buffer buffer-a)
       (kill-buffer buffer-b)))))

(ert-deftest glassmacs-sessions-restart-same-process-name-is-new-incarnation ()
  (gs-test--with-env
   (let* ((first-console (gs-test--console "R-restart"))
          (first-process (car first-console))
          (first-buffer (cdr first-console))
          (first-session (glassmacs-sessions-register first-process))
          (second-buffer (generate-new-buffer " *R-restart-2*"))
          second-process second-session)
     (unwind-protect
         (progn
           (with-current-buffer first-buffer
             (setq-local glassmacs-r-target-session
                         (glassmacs-session-id first-session))
             (setq glassmacs-r--output-suppressed t))
           (delete-process first-process)
           (glassmacs-sessions-refresh)
           (with-current-buffer second-buffer
             (comint-mode)
             (setq-local inferior-ess-primary-prompt "> "
                         inferior-ess-secondary-prompt "+ "))
           (setq second-process
                 (make-process :name "R-restart" :buffer second-buffer
                               :command '("cat") :connection-type 'pipe :noquery t))
           (push second-process gs-test--procs)
           (setq second-session (glassmacs-sessions-register second-process))
           (should-not (eq first-process second-process))
           (should-not (equal (glassmacs-session-id first-session)
                              (glassmacs-session-id second-session)))
           (should-error
            (with-current-buffer first-buffer
              (glassmacs-sessions-resolve))
            :type 'user-error)
           (with-current-buffer second-buffer
             (should-not glassmacs-r--output-suppressed)))
       (kill-buffer first-buffer)
       (kill-buffer second-buffer)))))

(ert-deftest glassmacs-r-controls-reject-stale-source-targets ()
  (gs-test--with-env
   (let* ((old-process (gs-test--proc "R-stale-control"))
          (old-session (glassmacs-sessions-register old-process))
          (live-process (gs-test--proc "R-live-control"))
          (live-session (glassmacs-sessions-register live-process)))
     (delete-process old-process)
     (glassmacs-sessions-refresh)
     (with-temp-buffer
       (setq-local glassmacs-r-target-session (glassmacs-session-id old-session))
       (should-error (glassmacs-r-stop-displaying-output) :type 'user-error)
       (should-error (glassmacs-r-interrupt) :type 'user-error)
       (should-error (glassmacs-r-terminate-session) :type 'user-error))
     (should (process-live-p live-process))
     (should (eq (glassmacs-session-state live-session) 'ready)))))

(ert-deftest glassmacs-r-explicit-source-targets-stay-on-process-incarnation ()
  (gs-test--with-env
   (let* ((process-a (gs-test--proc "R-source-a"))
          (process-b (gs-test--proc "R-source-b"))
          (session-a (glassmacs-sessions-register process-a))
          (session-b (glassmacs-sessions-register process-b))
          entry-a entry-b)
     (with-temp-buffer
       (setq-local glassmacs-r-target-session (glassmacs-session-id session-a))
       (setq entry-a (glassmacs-queue-submit "a()")))
     (with-temp-buffer
       (setq-local glassmacs-r-target-session (glassmacs-session-id session-b))
       (setq entry-b (glassmacs-queue-submit "b()")))
     (should (equal (glassmacs-entry-session-id entry-a)
                    (glassmacs-session-id session-a)))
     (should (equal (glassmacs-entry-session-id entry-b)
                    (glassmacs-session-id session-b)))
     (should (eq (caar gs-test--sent) process-b))
     (should (eq (car (car (last gs-test--sent))) process-a)))))

(ert-deftest glassmacs-r-termination-orphans-pending-without-final-prompt ()
  (gs-test--with-env
   (let* ((console (gs-test--console "glassmacs-terminate-output"))
          (process (car console))
          (buffer (cdr console))
          (session (glassmacs-sessions-register process)))
     (unwind-protect
         (progn
           (let ((running (glassmacs-queue-submit "running()" session))
                 (pending (glassmacs-queue-submit "pending()" session)))
             (with-current-buffer buffer
               (setq glassmacs-r--output-suppressed t))
             (let ((noninteractive nil))
               (cl-letf (((symbol-function 'glassmacs-dialog-choose) (lambda (&rest _) 'terminate)))
                 (glassmacs-r-terminate-session session)))
             (glassmacs-sessions-refresh)
             (should-not (process-live-p process))
             (should (eq (glassmacs-entry-state running) 'uncertain))
             (should (eq (glassmacs-entry-state pending) 'orphaned))
             (should (eq (glassmacs-session-state session) 'terminated))
             (with-current-buffer buffer
               (should-not glassmacs-r--output-suppressed))
             (glassmacs-sessions--tick)
             (should (= 1 (length gs-test--sent)))))
       (kill-buffer buffer)))))

(ert-deftest glassmacs-r-output-buffer-truncates-retained-history ()
  (gs-test--with-env
   (let* ((glassmacs-r-output-buffer-maximum-lines 4)
          (console (gs-test--console "glassmacs-output-line-retention"))
          (process (car console))
          (buffer (cdr console)))
     (unwind-protect
         (with-current-buffer buffer
           (dotimes (index 12)
             (goto-char (process-mark process))
             (insert (format "output-%d\n" index))
             (set-marker (process-mark process) (point)))
           (comint-truncate-buffer)
           (should (<= (count-lines (point-min) (point-max)) 5))
           (should (string-match-p "output-11" (buffer-string)))
           (should-not (string-match-p "output-0\\b" (buffer-string))))
       (kill-buffer buffer)))))

;;; Optional real R/ESS integration

(ert-deftest glassmacs-r-interrupt-keeps-pending-work-paused ()
  (gs-test--with-env
   (let* ((process (gs-test--proc "R"))
          (session (glassmacs-sessions-register process))
          (interrupted nil))
     (process-put process 'busy t)
     (let ((pending (glassmacs-queue-submit "later" session)))
       (cl-letf (((symbol-function 'interrupt-process)
                  (lambda (proc) (setq interrupted proc))))
         (glassmacs-r-interrupt session))
       (should (eq interrupted process))
       (should (glassmacs-entry-held pending))
       (should (eq (glassmacs-entry-state pending) 'pending))))))

(ert-deftest glassmacs-r-terminate-requires-interactive-confirmation ()
  (gs-test--with-env
   (let* ((process (gs-test--proc "R"))
          (session (glassmacs-sessions-register process))
          (running (glassmacs-queue-submit "running" session)))
     (should-error (glassmacs-r-terminate-session session) :type 'user-error)
     (should (process-live-p process))
     (let ((noninteractive nil))
       (cl-letf (((symbol-function 'glassmacs-dialog-choose) (lambda (&rest _) 'terminate)))
         (glassmacs-r-terminate-session session)))
     (glassmacs-sessions-refresh)
     (should (eq (glassmacs-session-state session) 'terminated))
     (should (eq (glassmacs-entry-state running) 'uncertain)))))

(defun gs-test--ess-and-r-p ()
  (and (executable-find "R") (locate-library "ess-site")
       (not (getenv "GLASSMACS_SKIP_INTEGRATION"))))

(ert-deftest glassmacs-r-started-console-moves-ess-view-to-separate-frame ()
  "A startup-time ESS view is relocated without displacing its source."
  (let* ((glassmacs-r-console-placement 'separate-window)
         (source (generate-new-buffer " *glassmacs-start-source*"))
         (console-a (generate-new-buffer " *glassmacs-start-console-a*"))
         (console-b (generate-new-buffer " *glassmacs-start-console-b*"))
         (buffers (make-hash-table :test #'eq))
         (moves nil)
         (presentations nil))
    (unwind-protect
        (progn
          (puthash 'source-window source buffers)
          (cl-letf (((symbol-function 'window-live-p)
                     (lambda (window)
                       (memq window '(source-window console-window))))
                    ((symbol-function 'window-buffer)
                     (lambda (window) (gethash window buffers)))
                    ((symbol-function 'set-window-buffer)
                     (lambda (window buffer) (puthash window buffer buffers)))
                    ((symbol-function 'get-buffer-window)
                     (lambda (buffer &optional _all-frames)
                       (cl-loop for window in '(source-window console-window)
                                when (eq (gethash window buffers) buffer)
                                return window)))
                    ((symbol-function 'glassmacs-move-buffer-to)
                     (lambda (placement destination source-window)
                       (push (list placement destination source-window) moves)))
                    ((symbol-function 'glassmacs-present-buffer)
                     (lambda (buffer intent placement &optional destination)
                       (push (list buffer intent placement destination)
                             presentations))))
            ;; ESS replaces the source for session A, but opens session B in
            ;; a split beside the intact source.
            (puthash 'source-window console-a buffers)
            (glassmacs-r--present-started-console
             console-a 'source-window source)
            (should (eq (gethash 'source-window buffers) source))
            (puthash 'console-window console-b buffers)
            (glassmacs-r--present-started-console
             console-b 'source-window source)
            (should (eq (gethash 'source-window buffers) source))
            (should (equal presentations
                           `((,console-a move new-frame nil))))
            (should (equal moves '((new-frame nil console-window))))))
      (kill-buffer source)
      (kill-buffer console-a)
      (kill-buffer console-b))))

(ert-deftest glassmacs-r-started-console-honors-tab-placement ()
  "A new console follows the configured tab policy through shared placement."
  (let* ((glassmacs-r-console-placement 'new-tab)
         (source (generate-new-buffer " *glassmacs-tab-source*"))
         (console (generate-new-buffer " *glassmacs-tab-console*"))
         (buffers (make-hash-table :test #'eq))
         (move nil))
    (unwind-protect
        (progn
          (puthash 'source-window console buffers)
          (cl-letf (((symbol-function 'window-live-p)
                     (lambda (window) (eq window 'source-window)))
                    ((symbol-function 'window-buffer)
                     (lambda (window) (gethash window buffers)))
                    ((symbol-function 'set-window-buffer)
                     (lambda (window buffer) (puthash window buffer buffers)))
                    ((symbol-function 'window-frame)
                     (lambda (_window) 'source-frame))
                    ((symbol-function 'get-buffer-window)
                     (lambda (buffer &optional _all-frames)
                       (and (eq buffer console) 'source-window)))
                    ((symbol-function 'glassmacs-move-buffer-to)
                     (lambda (placement destination source-window)
                       (setq move (list placement destination source-window)))))
            (glassmacs-r--present-started-console
             console 'source-window source)
            (should (eq (gethash 'source-window buffers) source))
            (should (equal move '(new-tab source-frame source-window)))))
      (kill-buffer source)
      (kill-buffer console))))

(ert-deftest glassmacs-r-selecting-console-reuses-existing-window ()
  "Session selection focuses its existing view instead of making a duplicate."
  (let ((buffer (generate-new-buffer " *glassmacs-existing-console*"))
        (focused nil))
    (unwind-protect
        (cl-letf (((symbol-function 'glassmacs-presentation-find-suitable-view)
                   (lambda (candidate intent &rest _)
                     (should (eq candidate buffer))
                     (should (eq intent 'focus))
                     'console-window))
                  ((symbol-function 'window-frame)
                   (lambda (_window) 'console-frame))
                  ((symbol-function 'select-frame-set-input-focus)
                   (lambda (frame) (should (eq frame 'console-frame))))
                  ((symbol-function 'select-window)
                   (lambda (window) (setq focused window)))
                  ((symbol-function 'make-frame)
                   (lambda () (ert-fail "Selecting a session made a new frame")))
                  ((symbol-function 'display-graphic-p) (lambda (&optional _) t)))
          (glassmacs-r-display-console buffer)
          (should (eq focused 'console-window))
          (should (buffer-live-p buffer)))
      (kill-buffer buffer))))

(ert-deftest glassmacs-sessions-integration-real-ess ()
  (skip-unless (gs-test--ess-and-r-p))
  (require 'ess-site)
  (let ((glassmacs-sessions--list nil) (glassmacs-sessions--history nil)
        (default-directory temporary-file-directory)
        (ess-ask-for-ess-directory nil) (ess-history-file nil)
        (inhibit-message t) buffer)
    (unwind-protect
        (progn
          (save-window-excursion (setq buffer (R)))
          (let* ((s (car (glassmacs-sessions-refresh)))
                 (p (glassmacs-session-process s)))
            (should s)
            (let ((e1 (glassmacs-queue-submit "x <- 41L\nx + 1L" s))
                  (e2 (glassmacs-queue-submit "cat('glassmacs-ok\\n')" s)))
              (let ((deadline (+ (float-time) 30)))
                (while (and (< (float-time) deadline)
                            (not (eq (glassmacs-entry-state e2) 'completed)))
                  (accept-process-output p 0.1)
                  (glassmacs-sessions--tick)))
              (should (eq (glassmacs-entry-state e1) 'completed))
              (should (eq (glassmacs-entry-state e2) 'completed))
              (with-current-buffer buffer
                (should (string-match-p "glassmacs-ok" (buffer-string)))))
            (let ((pending (progn (glassmacs-queue-submit "Sys.sleep(5)" s)
                                  (glassmacs-queue-submit "y <- 1" s))))
              (kill-process p)
              (let ((deadline (+ (float-time) 10)))
                (while (and (< (float-time) deadline)
                            (eq (glassmacs-session-state s) 'ready))
                  (accept-process-output nil 0.1)
                  (glassmacs-sessions-refresh)))
              (should (eq (glassmacs-session-state s) 'terminated))
              (should (eq (glassmacs-entry-state pending) 'orphaned)))))
      (glassmacs-sessions--cancel-timer)
      (when (buffer-live-p buffer)
        (let ((kill-buffer-query-functions nil)) (kill-buffer buffer))))))

(ert-deftest glassmacs-r-output-budget-integration-real-ess ()
  (skip-unless (gs-test--ess-and-r-p))
  (require 'ess-site)
  (let ((glassmacs-r-pause-queue-on-error nil)
        (glassmacs-r-output-budget 64)
        (glassmacs-sessions--list nil)
        (glassmacs-sessions--history nil)
        (default-directory temporary-file-directory)
        (ess-ask-for-ess-directory nil) (ess-history-file nil)
        (inhibit-message t) buffer)
    (unwind-protect
        (progn
          (save-window-excursion (setq buffer (R)))
          (let* ((session (car (glassmacs-sessions-refresh))))
            (should session)
            (let* ((process (glassmacs-session-process session))
                 (large (glassmacs-queue-submit
                         "cat(paste(rep('x', 10000), collapse=''), '\\n')" session))
                 (empty (glassmacs-queue-submit "invisible(NULL)" session))
                 (warning (glassmacs-queue-submit
                           "warning('glassmacs-test-warning')" session))
                 (error (glassmacs-queue-submit
                         "stop('glassmacs-test-error')" session))
                 (after (glassmacs-queue-submit
                         "cat('glassmacs-after-flood\\n')" session))
                 (deadline (+ (float-time) 30)))
              (with-current-buffer buffer
                (should (memq #'glassmacs-r--filter-output
                              comint-preoutput-filter-functions)))
              (while (and (< (float-time) deadline)
                          (not (eq (glassmacs-entry-state after) 'completed)))
                (accept-process-output process 0.1)
                (glassmacs-sessions--tick))
              (should (eq (glassmacs-entry-state large) 'completed))
              (should (eq (glassmacs-entry-state empty) 'completed))
              (should (eq (glassmacs-entry-state warning) 'completed))
              (should (eq (glassmacs-entry-state error) 'failed))
              (should (eq (glassmacs-entry-state after) 'completed))
              (with-current-buffer buffer
                (should (string-match-p
                         (regexp-quote glassmacs-r-output-suppressed-marker)
                         (buffer-string)))
                (should (string-match-p "glassmacs-after-flood" (buffer-string)))
                (should (< (buffer-size) 2000))
                (should-not (process-get process 'busy))))))
      (glassmacs-sessions--cancel-timer)
      (when (buffer-live-p buffer)
        (let ((kill-buffer-query-functions nil)) (kill-buffer buffer))))))

(ert-deftest glassmacs-r-output-integration-real-ess-concurrent-sessions ()
  (skip-unless (gs-test--ess-and-r-p))
  (require 'ess-site)
  (let ((glassmacs-r-output-budget 64)
        (glassmacs-sessions--list nil)
        (glassmacs-sessions--history nil)
        (default-directory temporary-file-directory)
        (ess-ask-for-ess-directory nil) (ess-history-file nil)
        (inhibit-message t)
        buffer-a buffer-b session-a session-b process-a process-b)
    (unwind-protect
        (progn
          (save-window-excursion
            (setq buffer-a (R))
            (setq buffer-b (R)))
          (setq process-a (get-buffer-process buffer-a)
                process-b (get-buffer-process buffer-b)
                session-a (glassmacs-sessions-register process-a)
                session-b (glassmacs-sessions-register process-b))
          (should (not (eq process-a process-b)))
          (should-not (equal (process-name process-a) (process-name process-b)))
          (let* ((flood (glassmacs-queue-submit
                         "cat(paste(rep('a', 50000), collapse=''), '\\n')"
                         session-a))
                 (other (glassmacs-queue-submit
                         "cat('session-b-output\\n')" session-b))
                 (next (glassmacs-queue-submit
                        "cat('session-a-next\\n')" session-a))
                 (deadline (+ (float-time) 30))
                 recovery-seconds)
            (while (and (< (float-time) deadline)
                        (not (and (eq (glassmacs-entry-state next) 'completed)
                                  (eq (glassmacs-entry-state other) 'completed))))
              (accept-process-output nil 0.05)
              (glassmacs-sessions--tick))
            (should (eq (glassmacs-entry-state flood) 'completed))
            (should (eq (glassmacs-entry-state next) 'completed))
            (should (eq (glassmacs-entry-state other) 'completed))
            (setq recovery-seconds
                  (- (float-time (glassmacs-entry-started-at next))
                     (float-time (glassmacs-entry-submitted-at next))))
            (with-current-buffer buffer-a
              (should (string-match-p
                       (regexp-quote glassmacs-r-output-suppressed-marker)
                       (buffer-string)))
              (should (string-match-p "session-a-next" (buffer-string)))
              (should-not glassmacs-r--output-suppressed)
              (should (< (buffer-size) 5000)))
            (with-current-buffer buffer-b
              (should (string-match-p "session-b-output" (buffer-string)))
              (should-not glassmacs-r--output-suppressed))
            (princ (format "ESS/R concurrent output queue wait: %.6f seconds\n"
                           recovery-seconds))))
      (glassmacs-sessions--cancel-timer)
      (dolist (process (list process-a process-b))
        (when (and process (process-live-p process))
          (delete-process process)))
      (dolist (buffer (list buffer-a buffer-b))
        (when (buffer-live-p buffer)
          (let ((kill-buffer-query-functions nil)) (kill-buffer buffer)))))))

(ert-deftest glassmacs-r-output-interrupt-integration-real-ess ()
  (skip-unless (gs-test--ess-and-r-p))
  (require 'ess-site)
  (let ((glassmacs-r-output-budget 64)
        (glassmacs-sessions--list nil)
        (glassmacs-sessions--history nil)
        (default-directory temporary-file-directory)
        (ess-ask-for-ess-directory nil) (ess-history-file nil)
        (inhibit-message t) buffer)
    (unwind-protect
        (progn
          (save-window-excursion (setq buffer (R)))
          (let* ((session (car (glassmacs-sessions-refresh))))
            (should session)
            (let* ((process (glassmacs-session-process session))
                   (running (glassmacs-queue-submit
                             "repeat { cat(strrep('x', 1000), '\\n'); flush.console() }"
                             session))
                   (pending (glassmacs-queue-submit "cat('must-not-replay\\n')" session))
                   (deadline (+ (float-time) 10)))
              (while (and (< (float-time) deadline)
                          (not (with-current-buffer buffer
                                 glassmacs-r--output-suppressed)))
                (accept-process-output process 0.05))
              (should (with-current-buffer buffer glassmacs-r--output-suppressed))
              (glassmacs-r-interrupt session)
              (setq deadline (+ (float-time) 15))
              (while (and (< (float-time) deadline)
                          (or (process-get process 'busy)
                              (with-current-buffer buffer
                                glassmacs-r--output-suppressed)))
                (accept-process-output process 0.05)
                (glassmacs-sessions--tick))
              (should (process-live-p process))
              (should (eq (glassmacs-entry-state running) 'uncertain))
              (should (eq (glassmacs-entry-state pending) 'pending))
              (should (glassmacs-entry-held pending))
              (should-not (with-current-buffer buffer
                            glassmacs-r--output-suppressed))
              ;; Work submitted after the interrupt runs and is echoed.
              (let ((after (glassmacs-queue-submit
                            "cat('after-interrupt-ok\\n')" session)))
                (setq deadline (+ (float-time) 15))
                (while (and (< (float-time) deadline)
                            (not (eq (glassmacs-entry-state after) 'completed)))
                  (accept-process-output process 0.05)
                  (glassmacs-sessions--tick))
                (should (eq (glassmacs-entry-state after) 'completed))
                (should (eq (glassmacs-entry-state pending) 'pending))
                (with-current-buffer buffer
                  (save-excursion
                    (goto-char (point-min))
                    (should (search-forward
                             "> cat('after-interrupt-ok\\n')" nil t))
                    (should (search-forward "after-interrupt-ok" nil t))))))))
      (glassmacs-sessions--cancel-timer)
      (when (buffer-live-p buffer)
        (let ((process (get-buffer-process buffer)))
          (when (and process (process-live-p process))
            (delete-process process)))
        (let ((kill-buffer-query-functions nil)) (kill-buffer buffer))))))

(ert-deftest glassmacs-r-output-termination-integration-real-ess ()
  (skip-unless (gs-test--ess-and-r-p))
  (require 'ess-site)
  (let ((glassmacs-r-output-budget 64)
        (glassmacs-sessions--list nil)
        (glassmacs-sessions--history nil)
        (default-directory temporary-file-directory)
        (ess-ask-for-ess-directory nil) (ess-history-file nil)
        (inhibit-message t) buffer)
    (unwind-protect
        (progn
          (save-window-excursion (setq buffer (R)))
          (let* ((session (car (glassmacs-sessions-refresh))))
            (should session)
            (let* ((process (glassmacs-session-process session))
                   (running (glassmacs-queue-submit
                             "repeat { cat(strrep('x', 1000), '\\n'); flush.console() }"
                             session))
                   (pending (glassmacs-queue-submit "cat('must-not-replay\\n')" session))
                   (deadline (+ (float-time) 10)))
              (while (and (< (float-time) deadline)
                          (not (with-current-buffer buffer
                                 glassmacs-r--output-suppressed)))
                (accept-process-output process 0.05))
              (should (with-current-buffer buffer glassmacs-r--output-suppressed))
              (let ((noninteractive nil))
                (cl-letf (((symbol-function 'glassmacs-dialog-choose) (lambda (&rest _) 'terminate)))
                  (glassmacs-r-terminate-session session)))
              (glassmacs-sessions-refresh)
              (should-not (process-live-p process))
              (should (eq (glassmacs-entry-state running) 'uncertain))
              (should (eq (glassmacs-entry-state pending) 'orphaned))
              (should (eq (glassmacs-session-state session) 'terminated))
              (with-current-buffer buffer
                (should-not glassmacs-r--output-suppressed)))))
      (glassmacs-sessions--cancel-timer)
      (when (buffer-live-p buffer)
        (let ((kill-buffer-query-functions nil)) (kill-buffer buffer))))))

;;; Bounded records

(ert-deftest glassmacs-sessions-history-is-bounded ()
  (gs-test--with-env
   (let ((glassmacs-sessions-history-limit 3))
     (dotimes (i 5)
       (glassmacs-sessions--record :test :index i))
     (should (equal (mapcar (lambda (event) (plist-get event :index))
                            (glassmacs-sessions-history))
                    '(2 3 4))))))

(ert-deftest glassmacs-queue-prunes-only-oldest-finished-entries ()
  (gs-test--with-env
   (let* ((glassmacs-sessions-finished-entry-limit 2)
          (p (gs-test--proc "R"))
          (s (glassmacs-sessions-register p))
          (sources nil))
     (dotimes (i 4)
       (glassmacs-queue-submit (format "x%d" i))
       (gs-test--finish-running p)
       (glassmacs-sessions--pump s))
     ;; x0..x3 have completed.  While R is busy the next submission stays
     ;; pending, and submitting it prunes finished entries down to two.
     (process-put p 'busy t)
     (glassmacs-queue-submit "pending")
     (setq sources (mapcar #'glassmacs-entry-source
                           (glassmacs-session-entries s)))
     (should (equal sources '("x2" "x3" "pending")))
     (should (eq (glassmacs-entry-state
                  (car (last (glassmacs-session-entries s))))
                 'pending)))))


(ert-deftest glassmacs-alpha-queue-hundred-commands-fifo-with-busy-process ()
  "A hundred queued snapshots must remain ordered and never send while busy."
  (gs-test--with-env
   (let* ((p (gs-test--proc "R"))
          (s (glassmacs-sessions-register p))
          (count 100)
          (expected (cl-loop for i below count collect (format "alpha_%03d" i))))
     (process-put p 'busy t)
     (dolist (source expected)
       (glassmacs-queue-submit source s))
     (should-not gs-test--sent)
     (should (= count (length (glassmacs-queue-pending s))))
     (dotimes (_ count)
       (gs-test--finish-running p)
       (glassmacs-sessions--pump s))
     (should (equal (mapcar #'cdr (reverse gs-test--sent)) expected))
     (gs-test--finish-running p)
     (glassmacs-sessions--pump s)
     (should-not (glassmacs-queue-pending s))
     (should (cl-every (lambda (entry) (eq (glassmacs-entry-state entry) 'completed))
                       (glassmacs-session-entries s))))))

(ert-deftest glassmacs-alpha-queue-hundred-commands-remain-pending-on-interrupt ()
  "An interrupted active command must not cause queued work to replay."
  (gs-test--with-env
   (let* ((p (gs-test--proc "R"))
          (s (glassmacs-sessions-register p)))
     (glassmacs-queue-submit "long_running()" s)
     (dotimes (i 100)
       (glassmacs-queue-submit (format "pending_%03d" i) s))
     (should (= 1 (length gs-test--sent)))
     (cl-letf (((symbol-function 'interrupt-process) (lambda (&rest _) nil)))
       (glassmacs-queue-interrupt s))
     (should (= 100 (length (glassmacs-queue-held s))))
     (gs-test--finish-running p)
     (dotimes (_ 5) (glassmacs-sessions--pump s))
     (should (= 1 (length gs-test--sent)))
     (should (= 100 (length (glassmacs-queue-pending s)))))))

(ert-deftest glassmacs-queue-interrupt-holds-old-but-runs-new-work ()
  "After an interrupt, held work waits but a new submission runs and echoes."
  (gs-test--with-env
   (let* ((p (gs-test--proc "R"))
          (s (glassmacs-sessions-register p))
          (echoed nil))
     (glassmacs-queue-submit "long_running()" s)
     (let ((old (glassmacs-queue-submit "depends_on_long()" s)))
       (cl-letf (((symbol-function 'interrupt-process) #'ignore))
         (glassmacs-queue-interrupt s))
       (should-not (glassmacs-session-paused s))
       (gs-test--finish-running p)
       (cl-letf (((symbol-function 'glassmacs-r--echo-submitted-command)
                  (lambda (_process source) (push source echoed))))
         (let ((new (glassmacs-queue-submit "after_interrupt()" s)))
           (should (eq (glassmacs-entry-state new) 'running))
           (should (equal echoed '("after_interrupt()")))
           (should (equal (cdar gs-test--sent) "after_interrupt()"))
           (should (eq (glassmacs-entry-state old) 'pending))
           (should (glassmacs-entry-held old))
           ;; Resume releases the held command after the new one finishes.
           (gs-test--finish-running p)
           (glassmacs-sessions--pump s)
           (should (eq (glassmacs-entry-state new) 'completed))
           (should (eq (glassmacs-entry-state old) 'pending))
           (glassmacs-queue-resume s)
           (should (eq (glassmacs-entry-state old) 'running))
           (should-not (glassmacs-entry-held old))
           (should (equal echoed '("depends_on_long()"
                                   "after_interrupt()")))))))))


(ert-deftest glassmacs-alpha-two-session-hundred-command-isolation ()
  "Two backlogged R sessions dispatch only their own ordered snapshots."
  (gs-test--with-env
   (let* ((p1 (gs-test--proc "R-alpha-a"))
          (p2 (gs-test--proc "R-alpha-b"))
          (s1 (glassmacs-sessions-register p1))
          (s2 (glassmacs-sessions-register p2)))
     (process-put p1 'busy t)
     (process-put p2 'busy t)
     (dotimes (i 100)
       (glassmacs-queue-submit (format "a_%03d" i) s1)
       (glassmacs-queue-submit (format "b_%03d" i) s2))
     (should-not gs-test--sent)
     (dotimes (_ 100)
       (gs-test--finish-running p1)
       (glassmacs-sessions--pump s1))
     (should (= 100 (length gs-test--sent)))
     (should (= 100 (length (glassmacs-queue-pending s2))))
     (dotimes (_ 100)
       (gs-test--finish-running p2)
       (glassmacs-sessions--pump s2))
     (let ((ordered (reverse gs-test--sent)))
       (should (equal (mapcar #'cdr (cl-remove-if-not
                                    (lambda (sent) (eq (car sent) p1)) ordered))
                      (cl-loop for i below 100 collect (format "a_%03d" i))))
       (should (equal (mapcar #'cdr (cl-remove-if-not
                                    (lambda (sent) (eq (car sent) p2)) ordered))
                      (cl-loop for i below 100 collect (format "b_%03d" i))))))))


(ert-deftest glassmacs-alpha-output-flood-remains-bounded-and-recovers ()
  "Large chunks must be suppressed without losing the next primary prompt."
  (gs-test--with-env
   (let* ((glassmacs-r-output-budget 1024)
          (console (gs-test--console "glassmacs-alpha-output-flood"))
          (process (car console))
          (buffer (cdr console)))
     (unwind-protect
         (with-current-buffer buffer
           (let ((result (gs-test--filter-output process (make-string 131072 ?x))))
             (should (<= (length result)
                         (+ glassmacs-r-output-budget
                            (length glassmacs-r-output-suppressed-marker))))
             (should (string-match-p
                      (regexp-quote glassmacs-r-output-suppressed-marker) result))
             (should glassmacs-r--output-suppressed))
           (should (equal (gs-test--filter-output process "> " t) "> "))
           (should-not glassmacs-r--output-suppressed)
           (should (equal (gs-test--filter-output process "ok" ) "ok")))
       (kill-buffer buffer)))))

(ert-deftest glassmacs-console-navigation-choices-preserve-session-identity ()
  "Same-name consoles remain distinguishable without changing R targets."
  (gs-test--with-env
   (let* ((first (glassmacs-sessions-register (gs-test--proc "R-console-1")))
          (second (glassmacs-sessions-register (gs-test--proc "R-console-2")))
          (source (generate-new-buffer " *console-navigation-source*")))
     (unwind-protect
         (with-current-buffer source
           (setq-local glassmacs-r-target-session (glassmacs-session-id first))
           (let ((choices (glassmacs-r--live-console-choices)))
             (should (= (length choices) 2))
             (should (eq (cdar choices) first))
             (should (eq (cdadr choices) second))
             (should-not (equal (caar choices) (caadr choices))))
           (should (equal glassmacs-r-target-session
                          (glassmacs-session-id first))))
       (kill-buffer source)))))

(ert-deftest glassmacs-console-switch-does-not-retarget-source ()
  "Navigating to another session's console never changes execution routing."
  (gs-test--with-env
   (let* ((first (glassmacs-sessions-register (gs-test--proc "R-nav-first")))
          (second (glassmacs-sessions-register (gs-test--proc "R-nav-second")))
          (source (generate-new-buffer " *console-switch-source*"))
          (shown nil))
     (unwind-protect
         (with-current-buffer source
           (setq-local glassmacs-r-target-session (glassmacs-session-id first))
           (cl-letf (((symbol-function 'glassmacs-r--read-console-for-navigation)
                      (lambda () second))
                     ((symbol-function 'glassmacs-r-display-console)
                      (lambda (buffer) (setq shown buffer))))
             (glassmacs-r-switch-console))
           (should (eq shown (glassmacs-session-buffer second)))
           (should (equal glassmacs-r-target-session
                          (glassmacs-session-id first))))
       (kill-buffer source)))))

(ert-deftest glassmacs-console-focus-linked-target-refuses-stale-id ()
  "A stale explicit association never falls back to another live console."
  (gs-test--with-env
   (let ((other (glassmacs-sessions-register (gs-test--proc "R-nav-other")))
         (shown nil))
     (with-temp-buffer
       (setq-local glassmacs-r-target-session "R-no-longer-live")
       (cl-letf (((symbol-function 'glassmacs-r-display-console)
                  (lambda (buffer) (setq shown buffer))))
         (should-error (glassmacs-r-show-target-console) :type 'user-error))
       (should-not shown)
       (should (equal glassmacs-r-target-session "R-no-longer-live")))
     (should (memq other (glassmacs-sessions-live))))))

(ert-deftest glassmacs-console-focus-linked-target-uses-exact-session ()
  "Focus targets the linked process, never whichever console was last used."
  (gs-test--with-env
   (let* ((first (glassmacs-sessions-register (gs-test--proc "R-nav-linked")))
          (_other (glassmacs-sessions-register (gs-test--proc "R-nav-unrelated")))
          (shown nil))
     (with-temp-buffer
       (setq-local glassmacs-r-target-session (glassmacs-session-id first))
       (cl-letf (((symbol-function 'glassmacs-r-display-console)
                  (lambda (buffer) (setq shown buffer))))
         (glassmacs-r-show-target-console))
       (should (eq shown (glassmacs-session-buffer first)))
       (should (equal glassmacs-r-target-session
                      (glassmacs-session-id first)))))))

(ert-deftest glassmacs-r-staging-keeps-terminal-command-short ()
  (let* ((process (make-process :name "stage-test" :command '("cat")
                                ;; A buffer, as every R console has one.
                                :buffer (generate-new-buffer " *stage-test*")
                                :connection-type 'pipe :noquery t))
         (source (concat "x <- \"" (make-string 40000 ?a) "\"\n"))
         (entry (glassmacs-entry--make :source source))
         sent)
    (unwind-protect
        (cl-letf (((symbol-function 'glassmacs-sessions--send)
                   (lambda (_ command) (setq sent command))))
          (glassmacs-sessions--dispatch-staged process entry)
          (should (< (string-bytes sent) 1000))
          (let ((dir (glassmacs-entry-job-directory entry)))
            (with-temp-buffer
              (insert-file-contents (expand-file-name "source.R" dir))
              (should (equal (buffer-string) source)))
            (should-not (glassmacs-sessions--submission-result entry))
            (glassmacs-sessions--job-write (expand-file-name "result" dir) "failed\n")
            (should (eq (glassmacs-sessions--submission-result entry) 'failed))))
      (let ((buffer (process-buffer process)))
        (delete-process process)
        (kill-buffer buffer))
      (glassmacs-sessions--cleanup-job entry))))

(ert-deftest glassmacs-r-only-local-r-gets-staged-files ()
  "A file staged on this computer must never be the only copy R is given.
R over SSH, in a remote directory, or started from a shell gets the code."
  (let ((buffer (generate-new-buffer " *local-r-test*"))
        (command '("/usr/local/bin/R" "--no-save"))
        (remote nil))
    (unwind-protect
        (cl-letf (((symbol-function 'process-buffer) (lambda (_) buffer))
                  ((symbol-function 'process-command) (lambda (_) command))
                  ((symbol-function 'process-get) (lambda (&rest _) remote)))
          (with-current-buffer buffer (setq default-directory "/tmp/"))
          (dolist (program '("R" "/usr/local/bin/R" "R-4.5.2" "Rterm.exe"))
            (setq command (list program))
            (should (glassmacs-sessions--local-r-p 'process)))
          (dolist (program '("ssh" "mosh" "/bin/zsh" "Rscript-in-docker" "radian"))
            (setq command (list program))
            (should-not (glassmacs-sessions--local-r-p 'process)))
          (setq command '("R") remote t)
          (should-not (glassmacs-sessions--local-r-p 'process))
          (setq remote nil)
          (with-current-buffer buffer (setq default-directory "/ssh:host:/home/me/"))
          (should-not (glassmacs-sessions--local-r-p 'process))
          ;; Registered as remote: a console directory that looks local
          ;; later does not make its R local.
          (with-current-buffer buffer (setq default-directory "/tmp/"))
          (let ((glassmacs-sessions--list
                 (list (glassmacs-session--make
                        :id "R-1" :process 'process
                        :directory "/ssh:host:/home/me/"
                        :execution-identity
                        (glassmacs-remote-execution-identity "/ssh:host:/home/me/")))))
            (should-not (glassmacs-sessions--local-r-p 'process))))
      (kill-buffer buffer))))

(ert-deftest glassmacs-queue-typed-submission-follows-the-prompt ()
  "Without a result file, R's prompt decides, as for a remote session."
  (gs-test--with-env
   (let* ((p (gs-test--proc "R")) (s (glassmacs-sessions-register p))
          (typed (glassmacs-queue-submit "f()" s))
          (broken (glassmacs-queue-submit "g(" s)))
     (cl-letf (((symbol-function 'glassmacs-sessions--submission-result)
                (lambda (_) nil)))
       (setf (glassmacs-entry-typed typed) t)
       (process-put p 'busy nil)
       (glassmacs-sessions--pump s)
       (should (eq (glassmacs-entry-state typed) 'completed))
       (should (eq (glassmacs-entry-state broken) 'running))
       (setf (glassmacs-entry-typed broken) t)
       (process-put p 'busy nil)
       (process-put p 'sec-prompt t)
       (glassmacs-sessions--pump s)
       (should (eq (glassmacs-entry-state broken) 'uncertain))
       (should (string-match-p "incomplete expression"
                               (glassmacs-session-pause-reason s)))))))

(ert-deftest glassmacs-r-atomic-submission-integration-real-ess ()
  (skip-unless (gs-test--ess-and-r-p))
  (require 'ess-site)
  (let ((glassmacs-sessions--list nil)
        (glassmacs-sessions--history nil)
        (default-directory temporary-file-directory)
        (ess-ask-for-ess-directory nil) (ess-history-file nil)
        (glassmacs-r-pause-queue-on-error t)
        (glassmacs-r-echo-submitted-commands nil)
        (dir (make-temp-file "glassmacs-r-integration-" t))
        buffer)
    (unwind-protect
        (progn
          (save-window-excursion (setq buffer (R)))
          (let* ((process (get-buffer-process buffer))
                 (session (glassmacs-sessions-register process))
                 (started (expand-file-name "started" dir))
                 (forbidden (expand-file-name "forbidden" dir))
                 (entry (glassmacs-queue-submit
                         (format "writeLines('yes',%s)\ncat('> ')\nSys.sleep(20)\nwriteLines('bad',%s)"
                                 (json-encode-string started)
                                 (json-encode-string forbidden)) session))
                 (later (glassmacs-queue-submit "stop('intentional')" session))
                 (deadline (+ (float-time) 10)))
            (while (and (< (float-time) deadline) (not (file-exists-p started)))
              (accept-process-output process .05)
              (glassmacs-sessions--tick))
            (should (file-exists-p started))
            (accept-process-output process .2)
            (glassmacs-sessions--tick)
            (should (eq (glassmacs-entry-state entry) 'running))
            (should (eq (glassmacs-entry-state later) 'pending))
            (glassmacs-queue-interrupt session)
            (setq deadline (+ (float-time) 10))
            (while (and (< (float-time) deadline) (process-get process 'busy))
              (accept-process-output process .05))
            (should-not (file-exists-p forbidden))
            (should (glassmacs-entry-held later))
            (glassmacs-queue-resume session)
            (let ((after (glassmacs-queue-submit "x <- 123" session)))
              (setq deadline (+ (float-time) 10))
              (while (and (< (float-time) deadline)
                          (not (eq (glassmacs-entry-state later) 'failed)))
                (accept-process-output process .05)
                (glassmacs-sessions--tick))
              (should (eq (glassmacs-entry-state later) 'failed))
              (should (glassmacs-session-paused session))
              (should (eq (glassmacs-entry-state after) 'pending)))))
      (glassmacs-sessions--cancel-timer)
      (when (buffer-live-p buffer)
        (when-let* ((process (get-buffer-process buffer))) (delete-process process))
        (let ((kill-buffer-query-functions nil)) (kill-buffer buffer)))
      (delete-directory dir t))))

(ert-deftest glassmacs-r-interrupt-fences-dispatch-until-result ()
  (gs-test--with-env
   (let* ((process (gs-test--proc "R"))
          (session (glassmacs-sessions-register process))
          (running (glassmacs-queue-submit "slow()" session))
          (dir (make-temp-file "glassmacs-fence-test-" t))
          receipt)
     (unwind-protect
         (cl-letf (((symbol-function 'interrupt-process) #'ignore)
                   ((symbol-function 'glassmacs-sessions--submission-result)
                    (lambda (_) receipt)))
           (setf (glassmacs-entry-job-directory running) dir)
           (glassmacs-queue-interrupt session)
           (process-put process 'busy nil)
           (let ((fresh (glassmacs-queue-submit "fresh()" session)))
             (should (eq (glassmacs-entry-state fresh) 'pending))
             (should (= 1 (length gs-test--sent)))
             ;; R is idle but never confirmed: only the user can go on.
             (cl-letf (((symbol-function 'glassmacs-dialog-choose)
                        (lambda (&rest _) 'cancel)))
               (should-not (glassmacs-queue-resume session)))
             (should (eq (glassmacs-entry-state fresh) 'pending))
             ;; While R is still stopping there is nothing to ask.
             (process-put process 'busy t)
             (should-error (glassmacs-queue-resume session) :type 'user-error)
             (process-put process 'busy nil)
             (setq receipt 'uncertain)
             (glassmacs-sessions--pump session)
             (should (eq (glassmacs-entry-state fresh) 'running))
             (should-not (file-exists-p dir))))
       (when (file-directory-p dir) (delete-directory dir t))))))

(ert-deftest glassmacs-r-staged-code-behaves-like-typed-code-real-ess ()
  "Errors, `.Last.value', UTF-8, long input and leaving the browser."
  (skip-unless (gs-test--ess-and-r-p))
  (require 'ess-site)
  (let ((glassmacs-sessions--list nil)
        (glassmacs-sessions--history nil)
        (default-directory temporary-file-directory)
        (ess-ask-for-ess-directory nil) (ess-history-file nil)
        (glassmacs-r-pause-queue-on-error nil)
        (inhibit-message t)
        (out (make-temp-file "glassmacs-r-typed-"))
        buffer)
    (unwind-protect
        (progn
          (save-window-excursion (setq buffer (R)))
          (let* ((process (get-buffer-process buffer))
                 (session (glassmacs-sessions-register process))
                 (wait (lambda (done)
                         (let ((deadline (+ (float-time) 10)))
                           (while (and (not (funcall done))
                                       (< (float-time) deadline))
                             (accept-process-output process 0.05)
                             (glassmacs-sessions--tick))
                           (funcall done))))
                 (run (lambda (source)
                        (let ((entry (glassmacs-queue-submit source session)))
                          (should (funcall wait
                                           (lambda ()
                                             (memq (glassmacs-entry-state entry)
                                                   '(completed failed uncertain)))))
                          (glassmacs-entry-state entry)))))
            (should (glassmacs-sessions--local-r-p process))
            (should (eq (funcall run "options(error = quote(handled <- TRUE))\n40 + 2")
                        'completed))
            (should (eq (funcall run "last <- .Last.value") 'completed))
            (should (eq (funcall run "inner <- function() stop('boom')\ninner()\nlast <- 0")
                        'failed))
            (should (eq (funcall run "calls <- length(traceback())") 'completed))
            (should (eq (funcall run (format "long <- nchar('%s')" (make-string 6000 ?a)))
                        'completed))
            ;; Quitting the browser ends the submission; it must not leave
            ;; the queue waiting for a result that never comes.
            (let ((entry (glassmacs-queue-submit (concat "(function() { browser(); one <- 1; "
                                                         "two <- 2 })()\nlast <- 1")
                                                 session)))
              (should (funcall wait (lambda ()
                                      (with-current-buffer buffer
                                        (save-excursion
                                          (goto-char (point-max))
                                          (search-backward "Browse[" nil t))))))
              (process-send-string process "Q\n")
              (should (funcall wait (lambda ()
                                      (eq (glassmacs-entry-state entry) 'failed)))))
            (should (eq (funcall run (format "writeLines(paste(last, handled, calls > 0, long, utf8ToInt('é')), %s)"
                                             (json-encode-string out)))
                        'completed))
            (with-current-buffer buffer
              (should (save-excursion (goto-char (point-min))
                                      (search-forward "Error in inner()" nil t)))))
          (should (equal (with-temp-buffer (insert-file-contents out)
                                           (string-trim (buffer-string)))
                         "42 TRUE TRUE 6000 233")))
      (glassmacs-sessions--cancel-timer)
      (when (buffer-live-p buffer)
        (when-let* ((process (get-buffer-process buffer))) (delete-process process))
        (let ((kill-buffer-query-functions nil)) (kill-buffer buffer)))
      (delete-file out))))

(provide 'test-glassmacs-sessions)
;;; test-glassmacs-sessions.el ends here
