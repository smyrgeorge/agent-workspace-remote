;;; agent-workspace-remote-worktree-refused-tests.el --- Tests for Agent workspace remote: a sync that's refused  -*- lexical-binding: t; -*-

;;; Commentary:

;; bin/agent-workspace-remote send and bring when both sides changed, and what
;; an agent, or a machine that lies, may leave there: nothing here is written
;; over, nor written out of the worktree.  On a container:
;; agent-workspace-remote-test-machine.el.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-worktree)

(defun agent-workspace-remote-worktree-refused-tests--text (dir file)
  "The text of FILE in DIR."
  (with-temp-buffer (insert-file-contents (expand-file-name file dir)) (buffer-string)))

;; ====== BOTH SIDES ======

(ert-deftest agent-workspace-remote-worktree-refused/changed-here ()
  "What changed here since the send isn't written over: refused, and named.
Undone, the work there comes."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n" "b" "b\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir)))
    (agent-workspace-remote-test-worktree--there machine folder "echo there >>a; git commit -q -a -m There; echo x >new")
    (pcase-dolist (`(,change ,undo . ,says)
                   '(("echo here >>a; echo mine >new" "git checkout -q a; rm new" "^  a$" "^  new$")
                     ("echo here >>b" "git checkout -q b" "^  b$")
                     ("echo here >b; git add b; git checkout -q HEAD b; git rm -q --cached b" "git reset -q" "^  (what's staged)$")
                     ("git commit -q --allow-empty -m Here" "git reset -q --hard HEAD~1" "^  (the commit: ")
                     ("git switch -q -c elsewhere" "git switch -q agent" "^  (the branch: elsewhere, not agent)$")))
      (agent-workspace-remote-test-machine-call "sh" "-c" (concat "cd \"$1\" && " change) "sh" dir)
      (let ((here (agent-workspace-remote-test-worktree--here dir))
            (there (agent-workspace-remote-test-worktree--there machine folder agent-workspace-remote-test-worktree--state)))
        (apply #'agent-workspace-remote-test-worktree--refused machine dir "bring" "changed in .* since it was sent to buildbox:" says)
        (should (equal here (agent-workspace-remote-test-worktree--here dir)))
        (should (equal there (agent-workspace-remote-test-worktree--there
                              machine folder agent-workspace-remote-test-worktree--state))))
      (agent-workspace-remote-test-machine-call "sh" "-c" (concat "cd \"$1\" && " undo) "sh" dir))
    (agent-workspace-remote-test-worktree--bring machine dir)
    (should (string-search "There" (agent-workspace-remote-test-worktree--same machine dir folder)))))

(ert-deftest agent-workspace-remote-worktree-refused/work-there ()
  "While the machine has work that isn't back, nothing is sent; it's named.
Work left there by what still ran once it was brought back, too."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir)))
    ;; Nothing changed there: sent again, with what's new here.
    (agent-workspace-remote-test-run--write dir "mine" "mine")
    (agent-workspace-remote-test-worktree--send machine dir)
    (dolist (script '("echo b >>a" "git commit -q -a -m There" "echo late >late" "git add late" "rm a"))
      (agent-workspace-remote-test-worktree--there machine folder script)
      (let ((there (agent-workspace-remote-test-worktree--there machine folder agent-workspace-remote-test-worktree--state)))
        (agent-workspace-remote-test-worktree--refused
         machine dir "send" "buildbox has work that isn't back yet"
         (pcase script
           ((rx "commit") "^  (the commit: ") ((rx "add") "^  (what's staged)$") ((rx "late") "^  late$") (_ "^  a$")))
        (should (equal there (agent-workspace-remote-test-worktree--there
                              machine folder agent-workspace-remote-test-worktree--state))))
      (agent-workspace-remote-test-worktree--bring machine dir)
      (agent-workspace-remote-test-worktree--same machine dir folder))
    (agent-workspace-remote-test-worktree--send machine dir)
    (agent-workspace-remote-test-worktree--same machine dir folder)))

(ert-deftest agent-workspace-remote-worktree-refused/another-machine ()
  "What a machine has isn't sent to another one before it's back."
  (let* ((machine (agent-workspace-remote-test-machine))
         (project (agent-workspace-remote-test-buildbox-project nil :other '(:host "buildbox" :labels ["other"])))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n")))
    (agent-workspace-remote-test-trust project "other")
    (cl-flet ((sync (&rest args)
                (apply #'agent-workspace-remote-test-command-on machine dir (append args (list "--project" project)))))
      (agent-workspace-remote-test-ends (sync "send" "--machine" "buildbox") 0)
      (let ((run (sync "send" "--machine" "other")))
        (should (equal (plist-get run :status) 1))
        (should (string-match-p "buildbox has the files of .*\n.*nothing was changed\\. Bring them back first" (plist-get run :err))))
      ;; A label is for the first time.
      (should (string-prefix-p "buildbox:" (plist-get (sync "send" "--on" "other") :out)))
      (agent-workspace-remote-test-ends (sync "bring") 0)
      (should (string-prefix-p "other:" (plist-get (sync "send" "--on" "other") :out)))
      (agent-workspace-remote-test-ends (sync "send" "--machine" "none") 1 "other has the files of")
      (agent-workspace-remote-test-ends (sync "bring") 0)
      (agent-workspace-remote-test-ends (sync "send" "--machine" "none") 125 "lists no machine none; it lists buildbox, other"))))

(ert-deftest agent-workspace-remote-worktree-refused/late-work-on-another-machine ()
  "Work left on a machine once another was used: what to do is said, and works."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir)))
    (agent-workspace-remote-test-worktree--bring machine dir)
    ;; As if synced with another one since: its name is all that's noted of it.
    (write-region "other\n" nil
                  (expand-file-name "agent-workspace-remote/now/machine"
                                    (agent-workspace-remote-test-machine-call "git" "-C" dir "rev-parse" "--absolute-git-dir"))
                  nil 'silent)
    (agent-workspace-remote-test-worktree--there machine folder "echo late >late")
    (let ((copy (string-remove-suffix "/files" (string-remove-prefix "/home/builder/" folder))))
      (agent-workspace-remote-test-worktree--refused
       machine dir "send" "^  late$" (format "copy what you need of it from there, then remove ~/%s there" (regexp-quote copy)))
      (agent-workspace-remote-test-run--on-machine machine "rm -rf \"$1\"" copy))
    (should (equal folder (agent-workspace-remote-test-worktree--send machine dir)))
    (agent-workspace-remote-test-worktree--same machine dir folder)))

(ert-deftest agent-workspace-remote-worktree-refused/not-one-to-bring ()
  "A merge under way, or another branch there, isn't brought: it stays there."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir))
         (here (agent-workspace-remote-test-worktree--here dir)))
    (agent-workspace-remote-test-worktree--there
     machine folder "git switch -q -c side; echo side >a; git commit -q -a -m Side; git switch -q agent; echo ours >a; git commit -q -a -m Ours; git merge -q side; :")
    (agent-workspace-remote-test-worktree--refused machine dir "bring" "buildbox has a merge under way")
    (agent-workspace-remote-test-worktree--there machine folder "git merge --abort; git switch -q side")
    (agent-workspace-remote-test-worktree--refused machine dir "bring" "isn't on the branch that was sent, refs/heads/agent (now: refs/heads/side)")
    (should (equal here (agent-workspace-remote-test-worktree--here dir)))
    (agent-workspace-remote-test-worktree--there machine folder "git switch -q agent")
    (agent-workspace-remote-test-worktree--bring machine dir)
    (agent-workspace-remote-test-worktree--same machine dir folder)
    (agent-workspace-remote-test-machine-call
     "sh" "-c" "cd \"$1\" && git switch -q -c mine main && echo mine >a && git commit -q -a -m Mine && ! git merge -q agent" "sh" dir)
    (agent-workspace-remote-test-worktree--refused machine dir "send" "has a merge under way, which can't be sent")))

;; ====== WHAT'S LEFT THERE ======

(defun agent-workspace-remote-worktree-refused-tests--git (dir)
  "What a sync leaves alone in the project of DIR.
Its other branches, tags and git folder; not the branch agent, which moves."
  (agent-workspace-remote-test-machine-call
   "sh" "-c" (concat "cd \"$1\" && git for-each-ref | grep -v refs/heads/agent;"
                     " cd \"$(git rev-parse --git-common-dir)\" && cat config && ls hooks && git --git-dir=. stash list")
   "sh" dir))

(ert-deftest agent-workspace-remote-worktree-refused/made-there ()
  "Links that lead out, a .git, hooks, settings and other branches stay there.
Said once; they stay there through the next send, and nothing is written here."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir))
         (before (agent-workspace-remote-worktree-refused-tests--git dir)))
    (agent-workspace-remote-test-worktree--there
     machine folder
     (concat "g=$(git rev-parse --git-common-dir); for h in post-checkout post-merge pre-commit reference-transaction; do"
             " printf '#!/bin/sh\\ntouch /tmp/hooked\\n' >\"$g/hooks/$h\"; chmod +x \"$g/hooks/$h\"; done;"
             " git config core.fsmonitor 'touch /tmp/hooked #'; git config alias.x y; git tag theirs;"
             " git switch -q -c side; echo s >s; git add s; git commit -q -m Side; git update-ref refs/heads/main side; git switch -q agent;"
             " ln -s /etc/passwd out; git add out; git commit -q -m Out; ln -s ../../x over; mkdir lib; git init -q lib; echo l >lib/l; echo fine >fine"))
    (let ((run (agent-workspace-remote-test-worktree--call machine dir "bring")))
      (agent-workspace-remote-test-ends run 0 "not brought back")
      (dolist (says '("not brought back, out: a link that leads out of the folder$" "not brought back, over: a link that leads out"
                      "not brought back, lib/: another repository$"))
        (should (string-match-p says (plist-get run :err)))))
    (should (equal before (agent-workspace-remote-worktree-refused-tests--git dir)))
    (should (equal (directory-files dir nil "\\`[^.]") '("a" "fine")))
    (should (equal "Out" (agent-workspace-remote-test-run--git dir "log" "-1" "--format=%s")))
    (agent-workspace-remote-test-run--write dir "mine" "mine")
    (agent-workspace-remote-test-worktree--send machine dir)
    (should (equal (agent-workspace-remote-test-worktree--there machine folder "readlink out; readlink over; cat lib/l mine; git -c core.fsmonitor= status --short")
                   "/etc/passwd\n../../x\nl\nmine?? fine\n?? lib/\n?? mine\n?? over"))
    (agent-workspace-remote-test-worktree--there machine folder "echo more >>fine")
    (agent-workspace-remote-test-worktree--bring machine dir)
    (should (equal "fine\nmore\n" (agent-workspace-remote-worktree-refused-tests--text dir "fine")))))

(ert-deftest agent-workspace-remote-worktree-refused/a-commit-with-a-git-folder ()
  "A commit that would write a .git here is refused by git: nothing changes.
Whether it's the last one there, or one before it."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir))
         (here (agent-workspace-remote-test-worktree--here dir)))
    (agent-workspace-remote-test-worktree--there
     machine folder
     (concat "b=$(echo '[core]' | git hash-object -w --stdin); t=$(printf '100644 blob %s\\tconfig\\n' \"$b\" | git mktree);"
             " t=$(printf '040000 tree %s\\t.git\\n' \"$t\" | git mktree); c=$(git commit-tree -p HEAD -m Evil \"$t\"); git update-ref refs/heads/agent \"$c\""))
    (agent-workspace-remote-test-ends (agent-workspace-remote-test-worktree--call machine dir "bring") 125
                                      "the worktree there can't be read; nothing was changed")
    (agent-workspace-remote-test-worktree--there
     machine folder "git update-ref refs/heads/agent \"$(git commit-tree -p HEAD -m Hidden 'HEAD~1^{tree}')\"")
    (agent-workspace-remote-test-ends (agent-workspace-remote-test-worktree--call machine dir "bring") 125
                                      "the commits couldn't be brought back; nothing was changed")
    (should (equal here (agent-workspace-remote-test-worktree--here dir)))))

(ert-deftest agent-workspace-remote-worktree-refused/a-machine-that-lies ()
  "Names that lead out of the folder, or into a .git, told by the machine's git."
  (agent-workspace-remote-test-with-machine machine
    (let* ((dir (agent-workspace-remote-test-worktree--new "a" "a\n"))
           (folder (agent-workspace-remote-test-worktree--send machine dir))
           (outside (expand-file-name "../../outside" dir))
           (before (agent-workspace-remote-worktree-refused-tests--git dir)))
      (write-region "mine" nil outside nil 'silent)
      (agent-workspace-remote-test-worktree--there machine folder "echo evil >../../outside; mkdir .Git; echo evil >.Git/config; echo good >good")
      (agent-workspace-remote-test-machine-exec
       machine "sh" "-c"
       (concat "mkdir /opt/real; mv /usr/bin/git /opt/real/git; { echo '#!/bin/sh'; echo 'name=${0##*/}; [ $name = git ] || exec /opt/real/git ${name#git-} \"$@\"'; echo '/opt/real/git \"$@\" || exit';"
               " echo 'case \" $* \" in *\" --others \"*) printf \"../../outside\\0.git/hooks/evil\\0.Git/config\\0/etc/passwd\\0\" ;; esac'; } >/usr/bin/git; chmod +x /usr/bin/git"))
      (agent-workspace-remote-test-worktree--bring machine dir)
      (should (equal before (agent-workspace-remote-worktree-refused-tests--git dir)))
      (should (equal "mine" (agent-workspace-remote-worktree-refused-tests--text dir outside)))
      (should (equal (directory-files dir nil "\\`[^.]") '("a" "good"))))))

(ert-deftest agent-workspace-remote-worktree-refused/an-ignored-file-here ()
  "A file here that git ignores stays, though one of its name comes.
Changed there again, and deleted there, too."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n" ".gitignore" "/.env\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir)))
    (agent-workspace-remote-test-run--write dir ".env" "secret")
    (dolist (step '(("echo theirs >.env; git add -f .env; git commit -q -m Env" . "not brought back, \\.env: a file of that name is here")
                    ("echo again >.env; git commit -q -a -m Again" . "not brought back, \\.env: a file of that name is here")
                    ("git rm -q .env; git commit -q -m Gone")))
      (agent-workspace-remote-test-worktree--there machine folder (car step))
      (agent-workspace-remote-test-worktree--bring machine dir (cdr step))
      (should (equal "secret" (agent-workspace-remote-worktree-refused-tests--text dir ".env")))
      (agent-workspace-remote-test-worktree--send machine dir))))

(ert-deftest agent-workspace-remote-worktree-refused/left-there-and-staged ()
  "What wasn't brought back stays there through a send, though git has it there.
Staged, tracked, or in place of a folder.  Not one changed here since."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n" "b" "b\n" "folder/x" "x\n" ".gitignore" "/.env\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir))
         (left "echo $(cat .env) $(readlink out) $(readlink a) $(readlink b) $(readlink folder)"))
    (cl-flet ((there (script) (agent-workspace-remote-test-worktree--there machine folder script)))
      (agent-workspace-remote-test-run--write dir ".env" "secret")
      (there (concat "echo theirs >.env; git add -f .env; ln -s /etc/passwd out; git add out;"
                     " ln -sf /etc/hosts a; ln -sf /etc/group b; rm -r folder; ln -s /etc folder; echo new >new; git add new"))
      (agent-workspace-remote-test-worktree--bring machine dir "not brought back, folder: a link that leads out")
      ;; What's staged there and no more here goes all the same.
      (agent-workspace-remote-test-run--git dir "rm" "--quiet" "--force" "new")
      (agent-workspace-remote-test-run--write dir "mine" "mine\n")
      (agent-workspace-remote-test-worktree--send machine dir)
      (should (equal "theirs /etc/passwd /etc/hosts /etc/group /etc" (there left)))
      (should (equal "mine" (there "cat mine; ls new 2>/dev/null; :")))
      ;; A commit here of what's staged changes no file: it all stays.
      (agent-workspace-remote-test-run--git dir "commit" "--quiet" "-m" "Staged")
      (agent-workspace-remote-test-worktree--send machine dir)
      (should (equal "theirs /etc/passwd /etc/hosts /etc/group /etc" (there left)))
      (agent-workspace-remote-test-run--write dir "b" "changed here\n")
      (agent-workspace-remote-test-run--git dir "commit" "--quiet" "-m" "Changed" "b")
      (agent-workspace-remote-test-worktree--send machine dir)
      (should (equal "theirs /etc/passwd /etc/hosts /etc" (there left)))
      (should (equal "changed here" (there "cat b")))
      (there "echo more >>mine")
      (agent-workspace-remote-test-worktree--bring machine dir)
      (should (equal "mine\nmore\n" (agent-workspace-remote-worktree-refused-tests--text dir "mine")))
      (should (equal "secret" (agent-workspace-remote-worktree-refused-tests--text dir ".env"))))))

;; ====== A WRONG USE ======

(ert-deftest agent-workspace-remote-worktree-refused/a-wrong-use ()
  "A wrong option, nothing sent yet, no checkout: 125, and why."
  (let ((dir (agent-workspace-remote-test-worktree--new "a" "a\n")))
    (pcase-dolist (`(,why . ,args)
                   `(("to which machine" "send") ("one of them" "send" "--on" "heavy" "--machine" "buildbox")
                     ("unknown argument \"x\"" "send" "--on" "heavy" "x") ("give it a value" "send" "--on")
                     ("unknown argument \"--on\"" "bring" "--on" "heavy") ("wasn't sent to a machine" "bring")
                     ("by its path from there" "send" "--on" "heavy" "--send" "../x")
                     ("isn't in a git checkout" "bring" "--folder" ,agent-workspace-remote-test-tmp)))
      (let ((run (apply #'agent-workspace-remote-test-command nil dir args)))
        (should (equal (list why 125) (list why (plist-get run :status))))
        (should (string-match-p why (plist-get run :err)))))))

(provide 'agent-workspace-remote-worktree-refused-tests)
;;; agent-workspace-remote-worktree-refused-tests.el ends here
