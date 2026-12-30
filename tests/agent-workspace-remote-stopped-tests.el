;;; agent-workspace-remote-stopped-tests.el --- Tests for Agent workspace remote: a job stopped  -*- lexical-binding: t; -*-

;;; Commentary:

;; A job is stopped on the machine, with all it started, when its command here
;; is interrupted, and when it takes longer than the machine's time limit.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)

(defun agent-workspace-remote-test-jobs--interrupted (machine)
  "A run on MACHINE interrupted, by each signal, leaves none of its job there."
  (let ((runs (cl-loop for signal in '(INT TERM HUP)
                       for seconds from 1601
                       collect (list signal seconds
                                     (agent-workspace-remote-test-run--start
                                      machine (agent-workspace-remote-test-run--repository "project" "a" "a")
                                      "--" "sh" "-c" (agent-workspace-remote-test-jobs--family seconds))))))
    (pcase-dolist (`(,_ ,seconds ,run) runs)
      (agent-workspace-remote-test-run--says run "started")
      (should-not (equal "" (agent-workspace-remote-test-jobs--left machine (format "sleep %d" seconds)))))
    (pcase-dolist (`(,signal ,_ ,run) runs) (signal-process run signal))
    (pcase-dolist (`(,signal ,seconds ,run) runs)
      (let ((end (agent-workspace-remote-test-command-end run)))
        (should (equal (list signal 130 "started\n") (list signal (plist-get end :status) (plist-get end :out))))
        (should (equal (plist-get end :err) "agent-workspace-remote: stopping the command on buildbox\n"))
        ;; At once: it ended only when they had.
        (should (equal "" (agent-workspace-remote-test-jobs--left machine (format "sleep %d" seconds))))))))

(ert-deftest agent-workspace-remote-stopped/interrupted ()
  "Interrupted, by each signal, a run leaves no process of its job there."
  (agent-workspace-remote-test-jobs--interrupted (agent-workspace-remote-test-machine)))

(ert-deftest agent-workspace-remote-stopped/interrupted-with-no-reader ()
  "Interrupted once nobody reads what it says, it stops its job all the same."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-run--repository "project" "a" "a"))
         (default-directory dir)
         (pid (make-temp-file "pid"))
         (process-environment (agent-workspace-remote-test-environment
                               (agent-workspace-remote-test-machine-path machine)))
         (run (make-process
               :name "no-reader" :noquery t :connection-type 'pipe
               :command (list "sh" "-c" "sh -c 'echo $$ >\"$0\"; exec \"$@\" 2>&1 </dev/null' \"$0\" \"$@\" | head -n 1" pid
                              agent-workspace-remote-test-command "run" "--on" "heavy"
                              "--project" (agent-workspace-remote-test-run--project)
                              "--" "sh" "-c" "echo started; sleep 1611"))))
    (unwind-protect
        (let (command)
          (agent-workspace-remote-test-wait
           (lambda () (string-match-p "sleep 1611" (agent-workspace-remote-test-jobs--left machine "sleep 1611")))
           "The job didn't begin")
          (setq command (with-temp-buffer (insert-file-contents pid) (string-to-number (buffer-string))))
          ;; Not 0: that would be this Emacs's own group.
          (should (> command 1))
          ;; Its first line read, `head' is gone.
          (sleep-for 1)
          (signal-process command 'SIGTERM)
          (agent-workspace-remote-test-jobs--none-left machine "sleep 1611"))
      (delete-process run))))

(ert-deftest agent-workspace-remote-stopped/interrupted-without-setsid ()
  "So it does on a machine that has no setsid."
  (agent-workspace-remote-test-with-machine machine
    ;; The tests' jobs call it: theirs is in their own PATH.
    (agent-workspace-remote-test-machine-exec machine "sh" "-c" "mkdir /opt/bin && mv \"$(command -v setsid)\" /opt/bin/")
    (let ((process-environment process-environment))
      (cl-letf* ((family (symbol-function 'agent-workspace-remote-test-jobs--family))
                 ((symbol-function 'agent-workspace-remote-test-jobs--family)
                  (lambda (seconds) (concat "PATH=$PATH:/opt/bin; " (funcall family seconds)))))
        (agent-workspace-remote-test-jobs--interrupted machine)))))

(ert-deftest agent-workspace-remote-stopped/parents-first ()
  "What's stopped is told so after its parent, whatever the order of their numbers.
A shell whose command was stopped before it would go on with its next one."
  (let* ((members (with-temp-buffer
                    (insert-file-contents agent-workspace-remote-test-command)
                    (re-search-forward "^members() {\\(?:.*\n\\)+?}$")
                    (match-string 0)))
         ;; Each the child of the one before; and one in the last one's group, its parent gone.
         (pids (cl-loop for n below 40 collect (+ 100 (mod (* n 377) 1009))))
         (rows (cl-loop for pid in pids and parent = 1 then pid
                        collect (format "%d %d %d S" pid parent (if (eq pid (car (last pids))) pid (car pids)))))
         (script (format "%s\nps() { cat <<'END'\n%s\n5000 1 %d S\nEND\n}\nroot=%d groups='' all=''\nmembers\necho $pids"
                         members (string-join (reverse rows) "\n") (car (last pids)) (car pids)))
         (found (mapcar #'string-to-number (split-string (car (process-lines "sh" "-c" script))))))
    (should (equal (seq-difference found '(5000)) pids))
    (should (memq 5000 found))))

(ert-deftest agent-workspace-remote-stopped/past-its-time ()
  "A job past its machine's timeout_minutes: 124, said, and none of it left.
Its files come back.  One whose command here was killed is stopped too."
  (agent-workspace-remote-test-with-machine machine
    (let* ((project (agent-workspace-remote-test-project
                     '(:buildbox (:host "buildbox" :labels ["heavy"] :max_jobs 2 :timeout_minutes 1))))
           (path (agent-workspace-remote-test-machine-path machine)))
      (agent-workspace-remote-test-trust project "buildbox")
      (cl-flet ((start (seconds)
                  (let ((dir (agent-workspace-remote-test-run--repository "project" "a" "a")))
                    (cons dir (agent-workspace-remote-test-command-start
                               path dir "run" "--project" project "--on" "heavy" "--get" "made" "--" "sh" "-c"
                               (concat "echo x >made; " (agent-workspace-remote-test-jobs--family seconds)))))))
        (let ((killed (cdr (start 1701)))
              (run (start 1702)))
          (dolist (one (list killed (cdr run))) (agent-workspace-remote-test-run--says one "started"))
          (signal-process killed 'KILL)
          ;; Longer than a wait of the tests'.
          (sleep-for 45)
          (should-not (equal "" (agent-workspace-remote-test-jobs--left machine "sleep 1702")))
          (let ((end (agent-workspace-remote-test-command-end (cdr run))))
            (should (equal (list 124 "started\n") (list (plist-get end :status) (plist-get end :out))))
            (should (string-match-p "buildbox: the command took longer than 60 seconds (timeout_minutes), and was stopped"
                                    (plist-get end :err))))
          (should (equal "" (agent-workspace-remote-test-jobs--left machine "sleep 1702")))
          (should (file-exists-p (expand-file-name "made" (car run))))
          (agent-workspace-remote-test-jobs--none-left machine "sleep 1701")
          (delete-process killed))))))

(provide 'agent-workspace-remote-stopped-tests)
;;; agent-workspace-remote-stopped-tests.el ends here
