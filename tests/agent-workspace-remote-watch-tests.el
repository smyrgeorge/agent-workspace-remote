;;; agent-workspace-remote-watch-tests.el --- Tests for Agent workspace remote: watch, output and cancel  -*- lexical-binding: t; -*-

;;; Commentary:

;; What the crew's Machines pane reads and does by bin/agent-workspace-remote:
;; watch (a machine's figures and its jobs, this computer's without a
;; connection), output (a running job's), cancel (a job that runs, one that
;; waits).

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)

;; ====== HELPERS ======

(defun agent-workspace-remote-test-watch--said (machine project &rest args)
  "What watch said once in PROJECT with ARGS: ((KEY . TEXT)...).
MACHINE: its `ssh' in PATH, or nil."
  (let* ((run (apply #'agent-workspace-remote-test-command
                     (and machine (agent-workspace-remote-test-machine-path machine)) project "watch" args))
         (lines (split-string (plist-get run :out) "\n" t))
         (name (car (split-string (or (car lines) "")))))
    (should (equal (list 0 "") (list (plist-get run :status) (plist-get run :err))))
    (should (equal (car lines) (concat name " watches")))
    (mapcar (lambda (line)
              (should (string-match (concat "\\`" name " \\([a-z]+\\) ?\\(.*\\)\\'") line))
              (cons (match-string 1 line) (match-string 2 line)))
            (cdr lines))))

(defun agent-workspace-remote-test-watch--jobs (machine project)
  "The jobs watch says are on MACHINE, buildbox in PROJECT: their fields."
  (cl-loop for (key . text) in (agent-workspace-remote-test-watch--said machine project "--machine" "buildbox")
           when (equal key "job") collect (split-string text "\t")))

(defun agent-workspace-remote-test-watch--wait-jobs (machine project count)
  "Wait until COUNT jobs are on MACHINE, as watch in PROJECT says: them."
  (let (jobs)
    (agent-workspace-remote-test-wait
     (lambda () (= count (length (setq jobs (agent-workspace-remote-test-watch--jobs machine project)))))
     (format "Not %d jobs there: %S" count jobs))
    jobs))

(defun agent-workspace-remote-test-watch--figures (said)
  "Check that SAID, what watch said once, has each figure, as it should be."
  (cl-flet ((number (key least most)
              (let ((text (cdr (assoc key said))))
                (should (string-match-p "\\`[0-9.]+\\'" text))
                (should (<= least (string-to-number text) most)))))
    (should (equal (caar said) "sample"))
    (should (equal (caar (last said)) "end"))
    (number "cores" 1 4096)
    (number "cpu" 0 100)
    (number "load" 0 10000))
  (pcase-let ((`(,used ,total) (mapcar #'string-to-number (split-string (cdr (assoc "memory" said))))))
    (should (< 0 used total)))
  (pcase-let ((`(,used ,free) (mapcar #'string-to-number (split-string (cdr (assoc "disk" said))))))
    (should (< 0 used))
    (should (<= 0 free))))

(defun agent-workspace-remote-test-watch--start (machine project agent dir &rest command)
  "Start COMMAND by run on MACHINE, buildbox in PROJECT, for AGENT, in DIR."
  (let ((process-environment (cons (if agent (concat "AGENT_WORKSPACE_AGENT=" agent) "AGENT_WORKSPACE_AGENT")
                                   process-environment)))
    (apply #'agent-workspace-remote-test-command-start (agent-workspace-remote-test-machine-path machine) dir
           "run" "--project" project "--on" "heavy" "--" command)))

(defun agent-workspace-remote-test-watch--as-user (machine project &rest args)
  "Run the command in PROJECT with ARGS, MACHINE's `ssh' in PATH, for no agent."
  (let ((process-environment (cons "AGENT_WORKSPACE_AGENT" process-environment)))
    (apply #'agent-workspace-remote-test-command-on machine project args)))

;; ====== TESTS ======

(ert-deftest agent-workspace-remote-watch/this-computer ()
  "Without --machine it's this computer, read with no connection."
  (let* ((ssh (agent-workspace-remote-test-machine-ssh))
         (project (agent-workspace-remote-test-project '(:buildbox (:host "host-a"))))
         (default-directory project)
         (process-environment (cons (concat "PATH=" (plist-get ssh :path)) process-environment))
         (said (agent-workspace-remote-test-watch--said nil project)))
    (agent-workspace-remote-test-watch--figures said)
    (should (equal (cdr (assoc "system" said)) (if (eq system-type 'darwin) "Darwin" "Linux")))
    (should (= 0 (file-attribute-size (file-attributes (plist-get ssh :log)))))))

(ert-deftest agent-workspace-remote-watch/a-machine ()
  "A machine's figures; a connection that watch opened closes with it."
  (agent-workspace-remote-test-with-machine machine
    (let* ((agent-workspace-remote-test-runtime-dir (make-temp-file "/tmp/aw-watch-" t))
           (project (agent-workspace-remote-test-buildbox-project)))
      (unwind-protect
          (let ((said (agent-workspace-remote-test-watch--said machine project "--machine" "buildbox")))
            (agent-workspace-remote-test-watch--figures said)
            (should (equal (cdr (assoc "system" said)) "Linux"))
            (should-not (assoc "job" said))
            (agent-workspace-remote-test-wait
             (lambda ()
               (not (directory-files-recursively agent-workspace-remote-test-runtime-dir "" nil)))
             "The connection is still open")
            (agent-workspace-remote-test-jobs--none-left machine "aw-remote-lock"))
        (delete-directory agent-workspace-remote-test-runtime-dir t)))))

(ert-deftest agent-workspace-remote-watch/not-trusted ()
  "A machine you don't trust isn't connected to, whichever the operation."
  (let* ((ssh (agent-workspace-remote-test-machine-ssh))
         (project (agent-workspace-remote-test-project '(:buildbox (:host "host-a"))))
         (process-environment (cons "AGENT_WORKSPACE_AGENT" process-environment)))
    (dolist (args '(("watch") ("output" "abc") ("cancel" "abc")))
      (let ((run (apply #'agent-workspace-remote-test-command (plist-get ssh :path) project
                        (append args '("--machine" "buildbox")))))
        (should (= 125 (plist-get run :status)))
        (should (string-match-p "buildbox isn't trusted yet" (plist-get run :err)))))
    (should (= 0 (file-attribute-size (file-attributes (plist-get ssh :log)))))))

(ert-deftest agent-workspace-remote-watch/jobs ()
  "The jobs there, whose each is; the output of one that runs; each cancelled.
A command whose job was cancelled ends with 130."
  (agent-workspace-remote-test-with-machine machine
    (let* ((project (agent-workspace-remote-test-buildbox-project))
           (first (agent-workspace-remote-test-run--repository "first" "a" "a"))
           (second (agent-workspace-remote-test-run--repository "second" "a" "a"))
           (runs (agent-workspace-remote-test-watch--start
                  machine project "ken" first "sh" "-c" "echo begun; echo wrong >&2; sleep 4321"))
           (waits nil))
      (agent-workspace-remote-test-run--says runs "begun")
      (setq waits (agent-workspace-remote-test-watch--start machine project nil second "sleep" "4322"))
      (pcase-let* ((`((,state ,seconds ,id ,what ,computer ,folder ,agent) (,state-2 ,_ ,id-2 ,what-2 ,_ ,folder-2 ,agent-2))
                    (agent-workspace-remote-test-watch--wait-jobs machine project 2)))
        (should (equal (list state agent folder) (list "runs" "ken" (directory-file-name first))))
        (should (string-match-p "\\`[0-9]+\\'" seconds))
        (should (string-prefix-p "sh -c echo begun" what))
        (should (equal computer (car (process-lines "uname" "-n"))))
        (should (equal (list state-2 agent-2 folder-2) (list "waits" "" (directory-file-name second))))
        (should (string-prefix-p "sleep 4322" what-2))
        ;; Output.
        (let ((output (agent-workspace-remote-test-watch--as-user machine project "output" id "--machine" "buildbox")))
          (should (equal output (list :status 0 :out "begun\n" :err "wrong\n"))))
        (agent-workspace-remote-test-ends
         (agent-workspace-remote-test-watch--as-user machine project "output" id-2 "--machine" "buildbox")
         125 "waits for its place")
        ;; An agent can't cancel, its own neither.
        (let ((process-environment (cons "AGENT_WORKSPACE_AGENT=ken" process-environment)))
          (agent-workspace-remote-test-ends
           (agent-workspace-remote-test-command-on machine project "cancel" id "--machine" "buildbox")
           125 "only the user cancels"))
        ;; The one that waits, then the one that runs.
        (agent-workspace-remote-test-ends
         (agent-workspace-remote-test-watch--as-user machine project "cancel" id-2 "--machine" "buildbox") 0)
        (let ((ended (agent-workspace-remote-test-command-end waits)))
          (should (= 130 (plist-get ended :status)))
          (should (string-match-p "the user cancelled the job" (plist-get ended :err))))
        (should (equal (list id) (mapcar #'caddr (agent-workspace-remote-test-watch--wait-jobs machine project 1))))
        (agent-workspace-remote-test-ends
         (agent-workspace-remote-test-watch--as-user machine project "cancel" id "--machine" "buildbox") 0)
        (let ((ended (agent-workspace-remote-test-command-end runs)))
          (should (= 130 (plist-get ended :status)))
          (should (string-match-p "the user cancelled the job" (plist-get ended :err))))
        (agent-workspace-remote-test-jobs--none-left machine "4321")
        (agent-workspace-remote-test-watch--wait-jobs machine project 0)
        (agent-workspace-remote-test-ends
         (agent-workspace-remote-test-watch--as-user machine project "cancel" id "--machine" "buildbox")
         125 "the job is over")
        ;; Nothing of the cancelling stays there.
        (should (equal "" (agent-workspace-remote-test-run--on-machine
                           machine "find .cache/agent-workspace-remote/jobs -type f")))))))

(ert-deftest agent-workspace-remote-watch/wrong-uses ()
  "A wrong use is said, and nothing is done."
  (let ((project (agent-workspace-remote-test-project '(:buildbox (:host "buildbox"))))
        (process-environment (cons "AGENT_WORKSPACE_AGENT" process-environment)))
    (pcase-dolist (`(,err . ,args) '(("which job" "output") ("which job" "cancel") ("letters and digits" "cancel" "../x")
                                     ("unknown argument \"abc\"" "watch" "abc") ("unknown argument \"--all\"" "output" "--all")
                                     ("give it a value" "watch" "--machine")))
      (agent-workspace-remote-test-ends
       (apply #'agent-workspace-remote-test-command nil project args) 125 err))))

(provide 'agent-workspace-remote-watch-tests)

;;; agent-workspace-remote-watch-tests.el ends here
