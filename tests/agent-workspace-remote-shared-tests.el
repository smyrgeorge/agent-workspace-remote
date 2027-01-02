;;; agent-workspace-remote-shared-tests.el --- Tests for Agent workspace remote: one limit for a machine's users  -*- lexical-binding: t; -*-

;;; Commentary:

;; A machine whose admin made the folder that its users share: the jobs and the
;; agents of all its accounts count as one.  What each account sees of
;; another's.  On containers of two accounts.  Its limits, and a folder that
;; can't be used: agent-workspace-remote-shared-limits-tests.el.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)
(require 'agent-workspace-remote-test-shared)

;; ====== THE JOBS ======

(ert-deftest agent-workspace-remote-shared/jobs-of-two-accounts ()
  "One account's job waits for another's, of a folder of the same name too.
Of another's it's told the account, and can neither read nor cancel it.
Nothing of the command, the folder and the computer is in the shared folder."
  (agent-workspace-remote-test-shared--with (machine builder maria nil)
    (let* ((project (agent-workspace-remote-test-shared--project))
           (dir (agent-workspace-remote-test-run--repository "app" "a" "a"))
           (from agent-workspace-remote-test-shared--from)
           (one (agent-workspace-remote-test-shared--start builder project "one" dir))
           two)
      (agent-workspace-remote-test-run--says one "one\n")
      (setq two (agent-workspace-remote-test-shared--start maria project "two" dir))
      (agent-workspace-remote-test-shared--says
       two (format "^agent-workspace-remote: buildbox: waiting for a place (max_jobs 1): builder %s$" from))
      ;; What's in the shared folder, and who can read it.
      (let ((tickets (agent-workspace-remote-test-shared--tickets machine))
            (computer (car (process-lines "uname" "-n"))))
        (should (string-match-p (format (concat "\\`builder %s\n[0-9]+\\.[0-9a-f]\\{12\\}\n\n\nrunning\n[0-9]+\n\n"
                                                "maria %s\n[0-9]+\\.[0-9a-f]\\{12\\}\n\n\nwaiting\n[0-9]+\\(?:\n\\)*\\'")
                                        from from)
                                tickets))
        (dolist (word (list "secret" "/app" computer))
          (should-not (string-search word tickets)))
        (should (equal "644 644" (string-replace "\n" " " (agent-workspace-remote-test-shared--root
                                                            machine "stat -c %a /var/lib/agent-workspace-remote/jobs/*")))))
      ;; The rest is in the home folder, which the other can't read.
      (let ((home "/home/builder/.cache/agent-workspace-remote"))
        (should (string-search "secret" (agent-workspace-remote-test-shared--root machine "cat \"$1\"/jobs/about.*" home)))
        (should (equal "600" (agent-workspace-remote-test-shared--root machine "stat -c %a \"$1\"/jobs/about.*" home)))
        (should (equal "secret" (agent-workspace-remote-test-shared--root machine "cat \"$1\"/app-*/files/secret" home)))
        (should (equal "" (agent-workspace-remote-test-shared--root
                           machine (concat "su maria -c 'cat " home "/jobs/about.* " home "/app-*/files/* "
                                           home "/app-*/runs/*/out' 2>/dev/null; :")))))
      ;; Each lists its own as ever, and the other's by its account.
      (cl-flet ((listed (account) (plist-get (agent-workspace-remote-test-shared--command account project "machines" "--jobs")
                                             :out)))
        (should (string-match-p (format "\\`buildbox: 1 running, 1 waiting\n  runs   sh -c .* one %s in .*/app\n  waits  another user's job: maria %s\n\\'" from from)
                                (listed builder)))
        (should (string-match-p (format "\\`buildbox: 1 running, 1 waiting\n  runs   another user's job: builder %s\n  waits  sh -c .* two %s in .*/app\n\\'" from from)
                                (listed maria))))
      (pcase-let* ((said (agent-workspace-remote-test-shared--watched maria project))
                   (`(,theirs ,own) (cl-loop for (key . text) in said when (equal key "job")
                                             collect (split-string text "\t"))))
        (should-not (assoc "limits" said))
        (should (equal (list (nth 0 theirs) (seq-drop theirs 4)) '("runs" ("" "" "" "builder"))))
        (should (string-match-p (format "\\`builder %s\\'" from) (nth 3 theirs)))
        (should (equal (list (nth 0 own) (length own) (nth 5 own)) (list "waits" 7 (directory-file-name dir))))
        (dolist (operation '("output" "cancel"))
          (agent-workspace-remote-test-ends
           (agent-workspace-remote-test-shared--command maria project operation (nth 2 theirs) "--machine" "buildbox")
           125 (format "buildbox: it's another user's job: builder %s$" from)))
        (should (process-live-p one))
        (let ((id (car (last (split-string (car (agent-workspace-remote-test-shared--names machine)) "\\.")))))
          (should (equal "one\n" (plist-get (agent-workspace-remote-test-shared--command
                                             builder project "output" id "--machine" "buildbox")
                                            :out)))))
      (should (equal "" (with-current-buffer (process-buffer two) (buffer-string))))
      (agent-workspace-remote-test-shared--go machine "one")
      (agent-workspace-remote-test-shared--ends one 0)
      (agent-workspace-remote-test-run--says two "two\n")
      (let ((id (car (last (split-string (car (agent-workspace-remote-test-shared--names machine)) "\\.")))))
        (agent-workspace-remote-test-ends
         (agent-workspace-remote-test-shared--command maria project "cancel" id "--machine" "buildbox") 0))
      (agent-workspace-remote-test-shared--ends two 130)
      (should-not (agent-workspace-remote-test-shared--names machine))
      (should (equal "" (agent-workspace-remote-test-shared--root
                         machine "find /home/*/.cache/agent-workspace-remote/jobs -type f"))))))

(ert-deftest agent-workspace-remote-shared/a-dead-job-of-another ()
  "A job killed there leaves its ticket: another account's job takes it away.
What the first account has of it goes with its next job, a day later."
  (agent-workspace-remote-test-shared--with (machine builder maria nil)
    (let* ((project (agent-workspace-remote-test-shared--project))
           (dir (agent-workspace-remote-test-run--repository "app" "a" "a"))
           (killed (agent-workspace-remote-test-shared--start builder project "killed" dir)))
      (cl-flet ((abouts () (agent-workspace-remote-test-shared--root
                            machine "ls /home/builder/.cache/agent-workspace-remote/jobs")))
        (agent-workspace-remote-test-run--says killed "killed\n")
        (signal-process killed 'KILL)
        (agent-workspace-remote-test-machine-exec machine "pkill" "-9" "-u" "builder")
        (agent-workspace-remote-test-command-end killed)
        (should (= 1 (length (agent-workspace-remote-test-shared--names machine))))
        (agent-workspace-remote-test-shared--go machine "next" "last")
        (agent-workspace-remote-test-shared--ends
         (agent-workspace-remote-test-shared--start maria project "next" dir) 0)
        (should-not (agent-workspace-remote-test-shared--names machine))
        (should (string-match-p "\\`about\\.[A-Za-z0-9]+\\'" (abouts)))
        (agent-workspace-remote-test-shared--root
         machine "touch -d '2020-01-01 00:00' /home/builder/.cache/agent-workspace-remote/jobs/about.*")
        (agent-workspace-remote-test-shared--ends
         (agent-workspace-remote-test-shared--start builder project "last" dir) 0)
        (should (equal "" (abouts)))))))

(ert-deftest agent-workspace-remote-shared/through-no-link ()
  "A link that another user put in the shared folder isn't written through.
The ticket takes its place, readable whatever the umask."
  (let* ((dir (file-name-as-directory (make-temp-file (expand-file-name "put-" agent-workspace-remote-test-tmp) t)))
         (mine (expand-file-name "mine" dir))
         (ticket (expand-file-name "ticket" dir)))
    (write-region "mine" nil mine nil 'silent)
    (make-symbolic-link mine ticket)
    (agent-workspace-remote-test-machine-call
     "sh" "-c" "eval \"$(sed -n '/^put() /p' \"$1\")\"; umask 077; echo ticket | put \"$2\"" "sh"
     agent-workspace-remote-test-command ticket)
    (should-not (file-symlink-p ticket))
    (should (= #o644 (file-modes ticket)))
    (should (equal '("mine" "ticket\n") (mapcar (lambda (file) (with-temp-buffer (insert-file-contents file) (buffer-string)))
                                                (list mine ticket))))))

;; ====== THE AGENTS ======

(ert-deftest agent-workspace-remote-shared/agents-of-two-accounts ()
  "One account's agent has the place: another's goes to the next machine.
With none left it doesn't start, and says who has it.  Its ticket is kept,
then running, then gone."
  (let ((next (agent-workspace-remote-test-machine-start "host-next")))
    (unwind-protect
        (agent-workspace-remote-test-with-machine machine
          (plist-put machine :host "host-first")
          (agent-workspace-remote-test-shared--set-up machine)
          (let* ((config (expand-file-name "config" (plist-get machine :dir)))
                 (project (agent-workspace-remote-test-project
                           '(:first (:host "host-first" :labels ["heavy"] :max_agents 1)
                             :next (:host "host-next" :labels ["heavy"] :max_agents 1))))
                 (from agent-workspace-remote-test-shared--from)
                 (paths (progn
                          (with-temp-file config
                            (insert-file-contents config)
                            (while (search-forward "Host buildbox" nil t) (replace-match "Host host-first")))
                          (mapcar (lambda (account)
                                    (plist-get (agent-workspace-remote-test-machine-ssh
                                                (agent-workspace-remote-test-shared--as machine account) next)
                                               :path))
                                  '("builder" "maria")))))
            (dolist (name '("first" "next")) (agent-workspace-remote-test-trust project name))
            (cl-flet ((tickets () (agent-workspace-remote-test-shared--tickets machine "agents/jobs")))
              ;; Kept while its files go, then its own.
              (should (equal 0 (plist-get (agent-workspace-remote-test-command
                                           (car paths) project "send" "--agent" "--on" "heavy" "--project" project)
                                          :status)))
              (should (string-match-p (format "\\`builder %s\n[0-9]+\\.[0-9a-f]\\{12\\}\n\n\nreserved\n[0-9]+" from) (tickets)))
              (should (string-match-p
                       (format "\\`first: no job; 1 agent\n  agent  another user's agent: builder %s, starting\n" from)
                       (plist-get (agent-workspace-remote-test-command (cadr paths) project "machines" "--jobs") :out)))
              (let ((ada (agent-workspace-remote-test-shared--agent
                          (car paths) project "ada" "--machine" "first" "--folder" project))
                    bob)
                (agent-workspace-remote-test-run--says ada "ada\n")
                (should (string-match-p (format "\\`builder %s\n[0-9]+\\.[0-9a-f]\\{12\\}\n\n\nrunning\n[0-9]+" from) (tickets)))
                (should (= 1 (length (agent-workspace-remote-test-shared--names machine "agents/jobs"))))
                (dolist (word '("ada" "project-")) (should-not (string-search word (tickets))))
                (should (equal "644" (agent-workspace-remote-test-shared--root
                                      machine "stat -c %a /var/lib/agent-workspace-remote/agents/jobs/*")))
                (should (string-match-p
                         (format "\\`first: no job; 1 agent\n  agent  ada %s in .*/project-" from)
                         (plist-get (agent-workspace-remote-test-command (car paths) project "machines" "--jobs") :out)))
                (setq bob (agent-workspace-remote-test-shared--agent (cadr paths) project "bob"))
                (agent-workspace-remote-test-run--says bob "bob\n")
                (should-not (equal "" (agent-workspace-remote-test-jobs--left next "done bob")))
                (let ((said (agent-workspace-remote-test-shared--ends
                             (agent-workspace-remote-test-shared--agent (cadr paths) project "eve") 125)))
                  (should (string-match-p (format "first: no place for an agent (max_agents 1): builder %s$" from) said))
                  (should (string-search "(first is full, next is full)" said)))
                (agent-workspace-remote-test-shared--go machine "ada")
                (agent-workspace-remote-test-shared--go next "bob")
                (agent-workspace-remote-test-shared--ends ada 0)
                (agent-workspace-remote-test-shared--ends bob 0)
                (should-not (agent-workspace-remote-test-shared--names machine "agents/jobs"))
                (should (equal "" (agent-workspace-remote-test-shared--root
                                   machine "find /home/*/.cache/agent-workspace-remote/agents/jobs -type f")))
                ;; A place kept, then given back, as what's sent is refused.
                (agent-workspace-remote-test-machine-call
                 "sh" "-c" (concat "cd \"$1\"; git config user.name T; git config user.email t@example.com;"
                                   " git switch -qc x; echo x >a; git add a; git commit -qm X;"
                                   " git switch -qc y HEAD~; echo y >a; git add a; git commit -qm Y; git merge x >/dev/null 2>&1; :")
                 "sh" project)
                (agent-workspace-remote-test-ends
                 (agent-workspace-remote-test-command
                  (cadr paths) project "send" "--agent" "--on" "heavy" "--project" project)
                 1 "a merge under way")
                (should-not (agent-workspace-remote-test-shared--names machine "agents/jobs"))
                (should (equal "" (agent-workspace-remote-test-shared--root
                                   machine "find /home/*/.cache/agent-workspace-remote/agents/jobs -type f")))))))
      (agent-workspace-remote-test-machine-remove next))))

(provide 'agent-workspace-remote-shared-tests)
;;; agent-workspace-remote-shared-tests.el ends here
