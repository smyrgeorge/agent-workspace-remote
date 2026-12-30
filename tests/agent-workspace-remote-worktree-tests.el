;;; agent-workspace-remote-worktree-tests.el --- Tests for Agent workspace remote: a worktree on a machine  -*- lexical-binding: t; -*-

;;; Commentary:

;; bin/agent-workspace-remote send and bring: a worktree in a clone on the
;; machine, the same as the one here, both ways; what git ignores, a project's
;; worktrees at once, and those that are gone.  On a container:
;; agent-workspace-remote-test-machine.el.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-worktree)

(defun agent-workspace-remote-worktree-tests--exists-p (machine folder file)
  "Non-nil if FILE is in FOLDER on MACHINE."
  (equal "yes" (agent-workspace-remote-test-worktree--there
                machine folder (format "if [ -e '%s' ] || [ -L '%s' ]; then echo yes; fi" file file))))

;; ====== BOTH WAYS ======

(ert-deftest agent-workspace-remote-worktree/git-works-there ()
  "git status, diff and commit work there, and main is there to compare with."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir)))
    (agent-workspace-remote-test-worktree--same machine dir folder)
    (should (equal (agent-workspace-remote-test-worktree--there
                    machine folder
                    "echo b >>a; git status --short; git diff --stat | tail -n 1; git commit -q -a -m Work; git diff --name-only main...HEAD; git log -1 --format='%an %ae %s'; git branch --show-current")
                   (concat "M a\n 1 file changed, 1 insertion(+)\na\nSomebody somebody@example.com Work\nagent")))
    (agent-workspace-remote-test-worktree--bring machine dir)
    (should (string-search "Somebody Work" (agent-workspace-remote-test-worktree--same machine dir folder)))))

(ert-deftest agent-workspace-remote-worktree/there ()
  "All that a worktree can have goes there, over what was there before."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (apply #'agent-workspace-remote-test-worktree--new agent-workspace-remote-test-worktree--files))
         (folder (agent-workspace-remote-test-worktree--send machine dir)))
    (agent-workspace-remote-test-machine-call "sh" "-c" (concat "cd \"$1\" && " agent-workspace-remote-test-worktree--work) "sh" dir)
    (should (equal folder (agent-workspace-remote-test-worktree--send machine dir)))
    (let ((state (agent-workspace-remote-test-worktree--same machine dir folder)))
      (dolist (line '("^ D gone$" "^R  moved -> \"moved to\"$" "^ M run.sh$" "^AM staged$" "^\\?\\? dangling$" "Second$"))
        (should (string-match-p line state))))
    (should-not (agent-workspace-remote-worktree-tests--exists-p machine folder "a.log"))
    (should-not (agent-workspace-remote-worktree-tests--exists-p machine folder "build"))
    ;; Undone here, it's undone there.
    (agent-workspace-remote-test-machine-call "sh" "-c" "cd \"$1\" && git reset -q --hard HEAD~1 && git clean -q -f -d" "sh" dir)
    (agent-workspace-remote-test-worktree--send machine dir)
    (should-not (string-match-p "Second\\|new" (agent-workspace-remote-test-worktree--same machine dir folder)))))

(ert-deftest agent-workspace-remote-worktree/and-back ()
  "All that an agent can do there comes back; what git ignores stays there."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (apply #'agent-workspace-remote-test-worktree--new agent-workspace-remote-test-worktree--files))
         (folder (agent-workspace-remote-test-worktree--send machine dir)))
    (agent-workspace-remote-test-worktree--there machine folder agent-workspace-remote-test-worktree--work)
    (agent-workspace-remote-test-run--write dir "mine.log" "mine")
    (agent-workspace-remote-test-worktree--bring machine dir)
    (let ((state (agent-workspace-remote-test-worktree--same machine dir folder)))
      (dolist (line '("^ D gone$" "^R  moved -> \"moved to\"$" "^ M run.sh$" "^AM staged$" "^\\?\\? dangling$" "Second$"))
        (should (string-match-p line state))))
    (should-not (file-exists-p (expand-file-name "a.log" dir)))
    (should-not (file-exists-p (expand-file-name "build" dir)))
    (should (file-exists-p (expand-file-name "mine.log" dir)))
    ;; Then a turn that undoes it, its last commit made anew.
    (agent-workspace-remote-test-worktree--send machine dir)
    (should (agent-workspace-remote-worktree-tests--exists-p machine folder "build/b"))
    (agent-workspace-remote-test-worktree--there
     machine folder "git reset -q --hard && git clean -q -f -d && echo 2 >>changed && git commit -q -a --amend -m Again")
    (agent-workspace-remote-test-worktree--bring machine dir)
    (should-not (string-match-p "Second\\|dangling" (agent-workspace-remote-test-worktree--same machine dir folder)))))

(ert-deftest agent-workspace-remote-worktree/another-branch-here ()
  "The branch opened here since is the one the next send has there.
So is none, and a branch whose name an old one's is in the way of."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir)))
    (dolist (args '(("switch" "--quiet" "--detach" "main") ("switch" "--quiet" "-c" "fix")
                    ("branch" "-m" "fix" "fix/one") ("branch" "-m" "fix/one" "fix")))
      (apply #'agent-workspace-remote-test-run--git dir args)
      (agent-workspace-remote-test-worktree--send machine dir)
      (agent-workspace-remote-test-worktree--same machine dir folder)
      (agent-workspace-remote-test-worktree--there machine folder "date >>a; git commit -q -a -m \"$(date)\"")
      (agent-workspace-remote-test-worktree--bring machine dir)
      (agent-workspace-remote-test-worktree--same machine dir folder))))

(ert-deftest agent-workspace-remote-worktree/a-main-checkout ()
  "A project's main checkout goes and comes too: here a shallow clone, on main.
Its submodule's files stay here, and it's no change on either side."
  (let* ((machine (agent-workspace-remote-test-machine))
         (library (agent-workspace-remote-test-run--repository "library" "l" "l"))
         (origin (agent-workspace-remote-test-run--repository "origin" "a" "a\n"))
         (dir (file-name-as-directory (concat (directory-file-name origin) "-clone"))))
    (agent-workspace-remote-test-run--git origin "branch" "-M" "main")
    (agent-workspace-remote-test-run--git origin "submodule" "--quiet" "add" library "sub")
    (agent-workspace-remote-test-run--git origin "commit" "--quiet" "-m" "Second")
    (agent-workspace-remote-test-run--git origin "clone" "--quiet" "--depth" "1" "--recurse-submodules" (concat "file://" origin) dir)
    (let ((folder (agent-workspace-remote-test-worktree--send machine dir)))
      (agent-workspace-remote-test-worktree--there
       machine folder "ls sub; echo b >>a; git -c user.name=T -c user.email=t@example.com commit -q -a -m Third; echo n >new")
      (agent-workspace-remote-test-worktree--bring machine dir)
      (cl-flet ((state (text) (split-string (replace-regexp-in-string "^## main.*" "## main" text) "\n")))
        (should (equal (state (agent-workspace-remote-test-worktree--here dir))
                       (state (agent-workspace-remote-test-worktree--there
                               machine folder agent-workspace-remote-test-worktree--state)))))
      (should (file-exists-p (expand-file-name "sub/l" dir)))
      (agent-workspace-remote-test-worktree--send machine dir))))

(ert-deftest agent-workspace-remote-worktree/changed-as-it-was-committed ()
  "A change of the same size, made in the second of a commit, goes there."
  (let ((machine (agent-workspace-remote-test-machine)))
    (dotimes (_ 3)
      (let ((dir (agent-workspace-remote-test-worktree--new "a" "a\n")))
        (agent-workspace-remote-test-machine-call
         "sh" "-c" "cd \"$1\" && echo one >a && git commit -q -a -m One && echo two >a" "sh" dir)
        ;; The first sync's index is made in a later second than the file.
        (sleep-for 1.2)
        (should (equal "two" (agent-workspace-remote-test-worktree--there
                              machine (agent-workspace-remote-test-worktree--send machine dir) "cat a")))))))

;; ====== WHAT GIT IGNORES ======

(ert-deftest agent-workspace-remote-worktree/ignored ()
  "What git ignores goes neither way, however it's told to, but for `send's."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n" ".gitignore" "/.deps\n" "tool/t" "t\n"))
         (exclude (agent-workspace-remote-test-machine-call "git" "-C" dir "rev-parse" "--git-path" "info/exclude")))
    (agent-workspace-remote-test-run--write dir ".deps/lib/x" "x" ".deps/lib/old" "old" "local.txt" "secret")
    (make-symbolic-link (expand-file-name "tool" dir) (expand-file-name ".deps/tool" dir))
    (make-directory (file-name-directory exclude) t)
    (write-region "local.txt\n" nil exclude nil 'silent)
    (let ((folder (agent-workspace-remote-test-worktree--send machine dir "--send" ".deps")))
      (agent-workspace-remote-test-worktree--same machine dir folder)
      (should (equal (agent-workspace-remote-test-worktree--there
                      machine folder "cat .deps/lib/x .deps/tool/t; ls; echo new >local.txt; echo y >.deps/lib/y; git status --short")
                     "xt\na\ntool"))
      (agent-workspace-remote-test-worktree--bring machine dir)
      (should-not (file-exists-p (expand-file-name ".deps/lib/y" dir)))
      (should (equal "secret" (with-temp-buffer (insert-file-contents (expand-file-name "local.txt" dir)) (buffer-string))))
      ;; What's no longer named, or no longer here, goes; what was made there stays.
      (delete-file (expand-file-name ".deps/lib/old" dir))
      (agent-workspace-remote-test-worktree--send machine dir "--send" ".deps")
      (should (equal (agent-workspace-remote-test-worktree--there machine folder "ls .deps/lib") "x\ny")))))

;; ====== SEVERAL WORKTREES ======

(ert-deftest agent-workspace-remote-worktree/two-at-once ()
  "Two worktrees of a project, new there, are sent and brought back at once.
They share a clone."
  (let* ((machine (agent-workspace-remote-test-machine))
         (one (agent-workspace-remote-test-worktree--new "a" "a\n"))
         (two (agent-workspace-remote-test-worktree--add one "other"))
         (path (agent-workspace-remote-test-machine-path machine))
         folders)
    (cl-flet ((both (operation &rest args)
                (mapcar #'agent-workspace-remote-test-command-end
                        (mapcar (lambda (dir)
                                  (apply #'agent-workspace-remote-test-command-start path dir operation
                                         "--project" (agent-workspace-remote-test-run--project) args))
                                (list one two)))))
      (dotimes (time 2)
        (let ((runs (both "send" "--on" "heavy")))
          (dolist (run runs) (agent-workspace-remote-test-ends run 0))
          (setq folders (mapcar (lambda (run) (string-remove-prefix "buildbox:" (string-trim (plist-get run :out)))) runs)))
        (dolist (folder folders)
          (agent-workspace-remote-test-worktree--there
           machine folder (format "echo %d >>a; git commit -q -a -m %s-%d" time (file-name-nondirectory folder) time)))
        (dolist (run (both "bring")) (agent-workspace-remote-test-ends run 0))
        (cl-mapc (lambda (dir folder) (agent-workspace-remote-test-worktree--same machine dir folder))
                 (list one two) folders)))
    (should-not (equal (car folders) (cadr folders)))
    (cl-flet ((clone (folder) (agent-workspace-remote-test-worktree--there machine folder "git rev-parse --git-common-dir")))
      (should (equal (clone (car folders)) (clone (cadr folders)))))))

(ert-deftest agent-workspace-remote-worktree/a-branch-that-moves-on ()
  "A branch that another worktree has now is that one's there too.
Not while the first one there has work on it that isn't back."
  (let* ((machine (agent-workspace-remote-test-machine))
         (one (agent-workspace-remote-test-worktree--new "a" "a\n"))
         (two (agent-workspace-remote-test-worktree--add one "other"))
         (first (agent-workspace-remote-test-worktree--send machine one)))
    (cl-flet ((git (dir &rest args) (apply #'agent-workspace-remote-test-run--git dir args)))
      (agent-workspace-remote-test-worktree--there machine first "echo b >>a; git commit -q -a -m Built")
      (git one "switch" "--quiet" "--detach")
      (git two "switch" "--quiet" "agent")
      (let ((run (agent-workspace-remote-test-worktree--call machine two "send" "--on" "heavy")))
        (agent-workspace-remote-test-ends run 125 "agent is the branch of another worktree there, .*with work that isn't back"))
      (git two "switch" "--quiet" "other")
      (git one "switch" "--quiet" "agent")
      (agent-workspace-remote-test-worktree--bring machine one)
      (git one "switch" "--quiet" "--detach")
      (git two "switch" "--quiet" "agent")
      (let ((second (agent-workspace-remote-test-worktree--send machine two)))
        (agent-workspace-remote-test-worktree--same machine two second)
        (agent-workspace-remote-test-worktree--there machine second "echo c >>a; git commit -q -a -m Reviewed")
        (agent-workspace-remote-test-worktree--bring machine two)
        (agent-workspace-remote-test-worktree--same machine two second)
        ;; The first goes on as if nobody had taken it.
        (agent-workspace-remote-test-worktree--send machine one)
        (agent-workspace-remote-test-worktree--same machine one first)))))

(ert-deftest agent-workspace-remote-worktree/gone ()
  "The worktree there of one that's gone here goes with the next send.
Not while it has work that isn't back.  Then its clone, once the project's gone."
  (agent-workspace-remote-test-with-machine machine
    (let* ((gone (agent-workspace-remote-test-worktree--new "a" "a\n"))
           (repository (file-name-directory (agent-workspace-remote-test-machine-call "git" "-C" gone "rev-parse" "--git-common-dir")))
           (busy (agent-workspace-remote-test-worktree--add gone "busy"))
           (stays (agent-workspace-remote-test-worktree--new "a" "a\n"))
           (gone-there (agent-workspace-remote-test-worktree--send machine gone))
           (busy-there (agent-workspace-remote-test-worktree--send machine busy)))
      (cl-flet ((remove-worktree (dir) (agent-workspace-remote-test-run--git repository "worktree" "remove" "--force" dir))
                (next (says)
                  (let ((run (agent-workspace-remote-test-worktree--call machine stays "send" "--on" "heavy")))
                    (agent-workspace-remote-test-ends run 0 says)))
                (there-p (folder) (equal "yes" (agent-workspace-remote-test-run--on-machine
                                                machine "if [ -e \"$1\" ]; then echo yes; fi" folder))))
        (agent-workspace-remote-test-worktree--there machine busy-there "echo work >new")
        (remove-worktree gone)
        (remove-worktree busy)
        (next (format "removed the copy of %s, a folder that is gone\n\\(.*\n\\)*.*kept the worktree of %s, a folder that is gone: it has work"
                      (regexp-quote (directory-file-name gone)) (regexp-quote (directory-file-name busy))))
        (should-not (there-p gone-there))
        (should (there-p (concat busy-there "/new")))
        (let ((run (agent-workspace-remote-test-worktree--call machine stays "bring")))
          (agent-workspace-remote-test-ends run 0))
        (let ((listed (agent-workspace-remote-test-command-on
                       machine (agent-workspace-remote-test-run--project) "machines" "--copies")))
          (dolist (line (list ", its clone$" ", an agent's worktree$" "an agent's worktree, gone: the next job there removes it, unless"))
            (should (string-match-p line (plist-get listed :out)))))
        ;; Undone there, it holds nothing; a job removes it too.
        (agent-workspace-remote-test-worktree--there machine busy-there "rm new")
        (delete-directory repository t)
        (should (string-match-p "removed the copy of .*/busy, a folder"
                                (plist-get (agent-workspace-remote-test-run--call machine stays "--on" "heavy" "--" "true") :err)))
        (agent-workspace-remote-test-run--call machine stays "--on" "heavy" "--" "true")
        (should (equal "1" (agent-workspace-remote-test-run--on-machine
                            machine "ls -d .cache/agent-workspace-remote/clones/* | wc -l | tr -d ' '")))))))

(ert-deftest agent-workspace-remote-worktree/send-and-bring ()
  "With --bring, what's on the machine is brought back, then all of it is sent."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "one" "one\n"))
         (there (agent-workspace-remote-test-worktree--send machine dir)))
    (agent-workspace-remote-test-worktree--there machine there "echo two >>one; echo new >new")
    (agent-workspace-remote-test-worktree--refused machine dir "send")
    (should (equal there (agent-workspace-remote-test-worktree--send machine dir "--bring")))
    (should (string-search "+two" (agent-workspace-remote-test-worktree--same machine dir there)))
    ;; Brought back since, and changed there again: it's back all the same.
    (agent-workspace-remote-test-worktree--bring machine dir)
    (agent-workspace-remote-test-worktree--there machine there "echo three >>one")
    (should (eql 0 (plist-get (agent-workspace-remote-test-worktree--call machine dir "send" "--on" "heavy" "--bring") :status)))
    (should (string-search "+three" (agent-workspace-remote-test-worktree--same machine dir there)))))

(defun agent-workspace-remote-worktree-tests--merging (dir)
  "Leave a merge under way in DIR, which has the file one."
  (agent-workspace-remote-test-machine-call
   "sh" "-c" (concat "cd \"$1\" && { git rev-parse -q --verify theirs || { git switch -qc theirs; echo theirs >one;"
                     " git commit -qam Theirs; git switch -qc ours HEAD~; echo ours >one; git commit -qam Ours; }; };"
                     " git merge theirs; [ -n \"$(git ls-files --unmerged)\" ]")
   "sh" dir))

(ert-deftest agent-workspace-remote-worktree/send-and-bring-refused ()
  "With --bring and nothing to bring back, it says why the send is refused.
The worktree was never sent, or the one there is gone."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "one" "one\n")))
    (cl-flet ((refused ()
                (let ((run (agent-workspace-remote-test-worktree--call machine dir "send" "--on" "heavy" "--bring")))
                  (agent-workspace-remote-test-ends run 1 "has a merge under way, which can't be sent")
                  (should (equal (plist-get run :out) ""))
                  (should-not (string-match-p "to bring back\\|Send them again" (plist-get run :err))))))
      (agent-workspace-remote-worktree-tests--merging dir)
      (refused)
      (agent-workspace-remote-test-run--git dir "merge" "--abort")
      (let ((there (agent-workspace-remote-test-worktree--send machine dir "--bring")))
        (agent-workspace-remote-test-run--on-machine machine "rm -rf \"$1\"" (string-remove-suffix "/files" there)))
      (agent-workspace-remote-worktree-tests--merging dir)
      (refused))))

(ert-deftest agent-workspace-remote-worktree/send-and-bring-not-reached ()
  "With --bring, both are said: the send's refusal, and why nothing came back.
The machine that had the files last isn't reached; the one they go to is."
  (let* ((machine (agent-workspace-remote-test-machine))
         (project (agent-workspace-remote-test-buildbox-project nil :other '(:host "nowhere.invalid" :labels ["other"])))
         (dir (agent-workspace-remote-test-worktree--new "one" "one\n")))
    (agent-workspace-remote-test-trust project "other")
    (agent-workspace-remote-test-worktree--send machine dir)
    (agent-workspace-remote-test-worktree--bring machine dir)
    (write-region "other\n" nil
                  (expand-file-name "agent-workspace-remote/now/machine"
                                    (agent-workspace-remote-test-machine-call "git" "-C" dir "rev-parse" "--absolute-git-dir"))
                  nil 'silent)
    (agent-workspace-remote-worktree-tests--merging dir)
    (let ((run (agent-workspace-remote-test-command-on machine dir "send" "--on" "heavy" "--bring" "--project" project)))
      (agent-workspace-remote-test-ends run 125 "other can't be reached over SSH")
      (should (string-match-p "has a merge under way, which can't be sent" (plist-get run :err))))))

(provide 'agent-workspace-remote-worktree-tests)
;;; agent-workspace-remote-worktree-tests.el ends here
