;;; agent-workspace-remote-repositories-tests.el --- An agent's other repositories there  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Yorgos S.

;; Author: Yorgos S.  <https://github.com/smyrgeorge>
;; Assisted-by: Claude:claude-opus-5-6
;; URL: https://github.com/smyrgeorge/agent-workspace-remote

;; This file is not part of GNU Emacs.

;; This program is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; This program is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; A crew's agent on a machine whose role names other repositories: its
;; worktrees of them go there and back with its own (docs/crew-agents.md).
;; Those lost with a connection: agent-workspace-remote-work-tests.el.

;;; Code:

(require 'ert)
(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-crew)
(require 'agent-workspace-remote-test-worktree)

(defun agent-workspace-remote-repositories-tests--answer (agent)
  "What AGENT's last command said, in its session."
  (car (last (split-string (agent-workspace-remote-test-crew--session agent) "end-of-prompt"))))

(defun agent-workspace-remote-repositories-tests--worktrees ()
  "The worktrees on the machine, their folders' names, sorted."
  (sort (mapcar (lambda (path) (replace-regexp-in-string "-[^-/]*\\'" "" (file-name-nondirectory path)))
                (split-string (agent-workspace-remote-test-crew--there
                               "ls -d .cache/agent-workspace-remote/clones/*/worktrees/*") "\n" t))
        #'string<))

;; ====== IN A CREW ======

(ert-deftest agent-workspace-remote-repositories/in-each ()
  "An issue with two repositories: what the agent does in each is here after.
Its instructions, its rules and its prompt name them where they are there.
`finish' is refused while one has changes that aren't committed, and names it.
Once they aren't its any more here, those there go, but for one with commits,
which stays here too."
  (agent-workspace-remote-test-crew
    (agent-workspace-remote-test-crew-repositories
      (let* ((ada (agent-workspace-remote-test-crew--new "ada"))
             (issue (agent-workspace-remote-test-crew--give ada "build,ui,flow"))
             (here (lambda (name) (directory-file-name (agent-workspace-repository-worktree ada name))))
             (there (lambda (name) (agent-workspace-place-text ada (funcall here name)))))
        (should (memq (agent-workspace-agent-state ada) '(done desk)))
        (dolist (name '("ui" "flow"))
          (should (string-prefix-p "/home/builder/.cache/" (funcall there name))))
        (let ((told (agent-workspace-remote-test-crew--there "cat sessions prompts")))
          (should-not (string-search "repositories/ada" told))
          (should (string-search (format "Yours of ui is %s, and of flow %s." (funcall there "ui") (funcall there "flow")) told))
          (should (string-search (format "Edit(/%s/kept/**)" (funcall there "ui")) told)))
        ;; A commit, and changes, in each.
        (agent-workspace-remote-test-crew--script
         (concat "for dir; do cd \"$dir\" || exit; cat one; echo done >done; git add done; git commit -qm Built;"
                 " echo there >>one; echo new >new; done"))
        (should (eq (agent-workspace-remote-test-crew--prompt
                     ada (format "sh: sh ~/do %s %s" (funcall here "ui") (funcall here "flow")))
                    'done))
        (should (string-search "[ui flow ]" (agent-workspace-remote-repositories-tests--answer ada)))
        (dolist (name '("ui" "flow"))
          (should (equal (agent-workspace-remote-test-crew--in-repository
                          ada name "git log -1 --format=%s; cat done one new; git status --short")
                         (concat "Built\ndone\n" name "\nthere\nnew\n M one\n?? new"))))
        ;; Changes made here go there.
        (agent-workspace-remote-test-crew--in-repository ada "flow" "git checkout -q one; rm new; git reset -q --hard main")
        (should (eq (agent-workspace-remote-test-crew--prompt ada (format "sh: cd %s; ls" (funcall here "flow"))) 'done))
        (should (string-search "[one ]" (agent-workspace-remote-repositories-tests--answer ada)))
        ;; Not committed in one.
        (let ((finish (format "agent-workspace finish %s --outcome done --notes Built" issue)))
          (agent-workspace-remote-test-crew--prompt ada (concat "sh: " finish))
          (let ((said (agent-workspace-remote-repositories-tests--answer ada)))
            (should (string-search "changes not committed" said))
            (should (string-search (concat "one, new in " (string-replace "/home/builder" "" (funcall there "ui")))
                                   (string-replace "~" "" (string-replace "/home/builder" "" said)))))
          (agent-workspace-remote-test-crew--prompt
           ada (format "sh: (cd %s; git add .; git commit -qm More); %s" (funcall here "ui") finish))
          (should (string-search ".ok.:true" (agent-workspace-remote-repositories-tests--answer ada))))
        (should (equal (agent-workspace-remote-test-crew--in-repository ada "ui" "git log -2 --format=%s") "More\nBuilt"))
        ;; Tidied here, and there with the next sync.
        ;; As the crew does once it sees that the issue is closed.
        (agent-workspace-give ada nil)
        (agent-workspace-remote-test-wait (lambda () (not (file-exists-p (funcall here "flow")))) "flow's tidied")
        (should (file-exists-p (funcall here "ui")))
        (should (equal (agent-workspace-remote-repositories-tests--worktrees) '("ada" "flow" "ui")))
        (should (eq (agent-workspace-remote-test-crew--prompt ada "sh: true") 'done))
        (should (equal (agent-workspace-remote-repositories-tests--worktrees) '("ada" "ui")))))))

(ert-deftest agent-workspace-remote-repositories/one-more ()
  "`agent-workspace repository' in a turn: its worktree is there as it answers.
Where it was said to be as the session started; and its work comes back."
  (agent-workspace-remote-test-crew
    (agent-workspace-remote-test-crew-repositories
      (let* ((ada (agent-workspace-remote-test-crew--new "ada"))
             (issue (agent-workspace-remote-test-crew--give ada "build"))
             (here (directory-file-name (agent-workspace-repository-worktree ada "ui"))))
        (should-not (file-exists-p here))
        (agent-workspace-remote-test-crew--script
         (concat "said=$(agent-workspace repository ui) || exit\n"
                 "dir=$(printf '%s' \"$said\" | sed -n 's/.*\"worktree\": *\"\\([^\"]*\\)\".*/\\1/p')\n"
                 "[ \"$dir\" = \"$1\" ] || echo \"not $1: $said\"\n"
                 "cd \"$dir\" && git branch --show-current && cat one && echo done >done && git add done && git commit -qm Built"))
        (should (eq (agent-workspace-remote-test-crew--prompt ada (format "sh: sh ~/do %s" here)) 'done))
        (should (string-match-p (format "\\[[a-z]+/%s-lexer ui \\]" (regexp-quote issue))
                                (agent-workspace-remote-repositories-tests--answer ada)))
        (should (equal (agent-workspace-remote-test-crew--in-repository ada "ui" "git log -1 --format=%s; cat done") "Built\ndone"))
        ;; Again: what's there meanwhile stays.  And one that isn't its role's.
        (agent-workspace-remote-test-crew--script
         (concat "cd \"$1\" && echo more >more && agent-workspace repository ui >/dev/null && cat more;"
                 " agent-workspace repository nothing"))
        (agent-workspace-remote-test-crew--prompt ada (format "sh: sh ~/do %s" here))
        (should (string-match-p "\\[more .*No role of this project lists a repository nothing"
                                (agent-workspace-remote-repositories-tests--answer ada)))
        (should (equal (agent-workspace-remote-test-crew--in-repository ada "ui" "cat more") "more"))))))

(ert-deftest agent-workspace-remote-repositories/one-not-synced ()
  "One that can't be brought back, or sent: the session names it.
The turn counts as not synced; the others are back."
  (agent-workspace-remote-test-crew
    (agent-workspace-remote-test-crew-repositories
      (let* ((ada (agent-workspace-remote-test-crew--new "ada"))
             (_ (agent-workspace-remote-test-crew--give ada "build,ui,flow"))
             (here (lambda (name) (directory-file-name (agent-workspace-repository-worktree ada name)))))
        (agent-workspace-send
         ada (format "sh: for dir in . %s %s; do (cd $dir; echo there >>one); done; touch ~/worked; until [ -e ~/go ]; do sleep 0.1; done"
                     (funcall here "flow") (funcall here "ui"))
         :submit t)
        (agent-workspace-remote-test-wait
         (lambda () (equal "yes" (agent-workspace-remote-test-crew--there "[ ! -e worked ] || echo yes"))) "it works")
        ;; The first of the two, so the one after it is seen to as well.
        (agent-workspace-remote-test-crew--in-repository ada "flow" "echo here >>one")
        (agent-workspace-remote-test-crew--there "touch go")
        (should (eq (agent-workspace-remote-test-crew--in ada 'stuck 'done) 'stuck))
        (let ((session (agent-workspace-remote-test-crew--session ada)))
          (should (string-search "its work couldn't be brought back from buildbox" session))
          (should (string-search "flow, the worktree of another repository in " session))
          (should-not (string-search "ui, the worktree of another repository in " session)))
        (should (equal (agent-workspace-remote-test-crew--here ada "cat one") "one\nthere"))
        (should (equal (agent-workspace-remote-test-crew--in-repository ada "ui" "cat one") "ui\nthere"))
        (should (equal (agent-workspace-remote-test-crew--in-repository ada "flow" "cat one") "flow\nhere"))
        (should (equal (agent-workspace-remote--work-left ada) "buildbox"))
        ;; Not sent either: the agent doesn't get the prompt.
        (should (eq (agent-workspace-remote-test-crew--prompt ada "sh: touch ~/got") 'stuck))
        (should (equal "" (agent-workspace-remote-test-crew--there "ls got 2>/dev/null; true")))
        (agent-workspace-remote-test-crew--in-repository ada "flow" "git checkout -q one")
        (should (eq (agent-workspace-remote-test-crew--prompt ada "sh: true") 'done))
        (should (equal (agent-workspace-remote-test-crew--in-repository ada "flow" "cat one") "flow\nthere"))
        (should-not (agent-workspace-remote--work-left ada))))))

(ert-deftest agent-workspace-remote-repositories/one-more-while-commands-run ()
  "One that its issue's new label gives it while a command it left still runs:
it's there as the agent is told, and its work comes back.  Those there already
stay as the command has them."
  (agent-workspace-remote-test-crew
    (agent-workspace-remote-test-crew-repositories
      (let* ((ada (agent-workspace-remote-test-crew--new "ada"))
             (issue (agent-workspace-remote-test-crew--give ada "build,flow"))
             (here (lambda (name) (directory-file-name (agent-workspace-repository-worktree ada name))))
             (there (agent-workspace-place-text ada (funcall here "ui"))))
        (agent-workspace-send ada (format "left: until [ -e ~/one ]; do sleep 0.1; done; cd %s; echo late >late; touch ~/did; until [ -e ~/go ]; do sleep 0.1; done"
                                          (funcall here "flow"))
                              :submit t)
        (agent-workspace-remote-test-crew--in ada 'waiting 'stuck)
        (agent-workspace-remote-test-crew--there "touch one; until [ -e did ]; do sleep 0.1; done")
        (agent-workspace--repositories-added ada (list :id issue :type "task" :title "The lexer") '("ui"))
        (should (file-exists-p (funcall here "ui")))
        (agent-workspace-remote-test-wait
         (lambda () (string-search "got the label ui" (agent-workspace-remote-test-crew--there "cat prompts"))) "it's told")
        (should (equal (agent-workspace-remote-test-crew--there (format "cat %s/one" there)) "ui"))
        (agent-workspace-remote-test-crew--in ada 'waiting 'stuck)
        (agent-workspace-send ada (format "sh: cd %s; echo done >done; git add done; git commit -qm Built; cat %s/late"
                                          (funcall here "ui") (funcall here "flow"))
                              :submit t)
        (agent-workspace-remote-test-crew--in ada 'working)
        (should (eq (agent-workspace-remote-test-crew--in ada 'waiting 'stuck) 'waiting))
        (should (string-search "[late ]" (agent-workspace-remote-repositories-tests--answer ada)))
        (agent-workspace-remote-test-crew--there "touch go")
        (should (memq (agent-workspace-remote-test-crew--in ada 'desk 'done 'stuck) '(desk done)))
        (should (equal (agent-workspace-remote-test-crew--in-repository ada "ui" "git log -1 --format=%s; cat done") "Built\ndone"))
        (should (equal (agent-workspace-remote-test-crew--in-repository ada "flow" "cat late") "late"))))))

(ert-deftest agent-workspace-remote-repositories/one-more-cut-off ()
  "`agent-workspace repository' whose send is cut off halfway passes, run again."
  (agent-workspace-remote-test-crew
    (agent-workspace-remote-test-crew-repositories
      (let ((rsync (expand-file-name "rsync" bin))
            (cut (expand-file-name "cut" bin)))
        ;; It fails once: the machine has begun to receive the files by then.
        (write-region (format "#!/bin/sh\ncase \" $* \" in *' --force '*) ! rm %s 2>/dev/null || exit 1 ;; esac\nexec %s \"$@\"\n"
                              (shell-quote-argument cut) (shell-quote-argument (executable-find "rsync")))
                      nil rsync nil 'silent)
        (set-file-modes rsync #o755)
        (let* ((ada (agent-workspace-remote-test-crew--new "ada"))
               (_ (agent-workspace-remote-test-crew--give ada "build,ui"))
               (here (directory-file-name (agent-workspace-repository-worktree ada "ui"))))
          (agent-workspace-remote-test-crew--script
           (concat "cd \"$1\" && echo more >more; touch ~/worked; until [ -e ~/go ]; do sleep 0.1; done\n"
                   "for time in 1 2; do agent-workspace repository ui >said 2>&1; echo \"status $?\"; cat said; rm said; done"))
          (agent-workspace-send ada (format "sh: sh ~/do %s" here) :submit t)
          (agent-workspace-remote-test-wait
           (lambda () (equal "yes" (agent-workspace-remote-test-crew--there "[ ! -e worked ] || echo yes"))) "it works")
          (write-region "" nil cut nil 'silent)
          (agent-workspace-remote-test-crew--there "touch go")
          (should (eq (agent-workspace-remote-test-crew--in ada 'stuck 'done) 'done))
          (should (string-match-p "\\[status 125 .*couldn't be sent to buildbox.* status 0 "
                                  (agent-workspace-remote-repositories-tests--answer ada)))
          (should-not (file-exists-p cut))
          (should (equal (agent-workspace-remote-test-crew--in-repository ada "ui" "cat more") "more")))))))

(ert-deftest agent-workspace-remote-repositories/work-in-a-half-handed-back ()
  "Work done in a worktree that's only half there, and its issue handed back:
the worktree stays, here and there, until the next turn has set the work aside."
  (agent-workspace-remote-test-crew
    (agent-workspace-remote-test-crew-repositories
      (let ((ssh (expand-file-name "ssh" bin))
            (cut (expand-file-name "cut" bin)))
        ;; The 4th sync's call from then on fails: the send's last one.
        (write-region (format "#!/bin/sh\ncut=%s\ncase \" $* \" in *aw-remote-sync*)
  if [ -e \"$cut\" ]; then
    echo >>\"$cut\"
    [ \"$(wc -l <\"$cut\")\" -ne 4 ] || { rm \"$cut\"; exit 255; }
  fi ;;
esac\nexec %s \"$@\"\n"
                              (shell-quote-argument cut)
                              (shell-quote-argument
                               (expand-file-name "bin/ssh" (plist-get agent-workspace-remote-test-crew--machine :dir))))
                      nil ssh nil 'silent)
        (set-file-modes ssh #o755)
        (let* ((ada (agent-workspace-remote-test-crew--new "ada"))
               (_ (agent-workspace-remote-test-crew--give ada "build,ui,flow"))
               (here (lambda (name) (directory-file-name (agent-workspace-repository-worktree ada name)))))
          (agent-workspace-remote-test-crew--script
           (concat "touch ~/worked; until [ -e ~/go ]; do sleep 0.1; done\n"
                   "agent-workspace repository ui; echo \"status $?\"; cd \"$1\" && echo mine >precious"))
          (agent-workspace-send ada (format "sh: sh ~/do %s" (funcall here "ui")) :submit t)
          (agent-workspace-remote-test-wait
           (lambda () (equal "yes" (agent-workspace-remote-test-crew--there "[ ! -e worked ] || echo yes"))) "it works")
          (write-region "" nil cut nil 'silent)
          (agent-workspace-remote-test-crew--there "touch go")
          (should (eq (agent-workspace-remote-test-crew--in ada 'stuck 'done) 'stuck))
          (should-not (file-exists-p cut))
          (let ((session (agent-workspace-remote-test-crew--session ada)))
            (should (string-search "status 125" session))
            (should (string-match-p "work was done there since.*\n *precious" session)))
          (should (equal (agent-workspace-remote--work-left ada) "buildbox"))
          (agent-workspace-give ada nil)
          (agent-workspace-remote-test-wait (lambda () (not (file-exists-p (funcall here "flow")))) "flow's tidied")
          (should (file-exists-p (funcall here "ui")))
          (should (eq (agent-workspace-remote-test-crew--prompt ada "sh: true") 'done))
          (should (equal (agent-workspace-remote-repositories-tests--worktrees) '("ada" "ui")))
          (should-not (agent-workspace-remote--work-left ada))
          (should (equal (agent-workspace-remote-test-crew--there
                          (concat "cd .cache/agent-workspace-remote/clones/ui-*/git &&"
                                  " git show \"$(git for-each-ref --format='%(refname)' refs/agent-workspace-remote-old):precious\""))
                         "mine")))))))

;; ====== THE COMMAND ======

(ert-deftest agent-workspace-remote-repositories/others ()
  "`--others': each worktree in that folder is synced too, whatever becomes of one.
What isn't a worktree is left alone, and a folder that isn't there is none."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "one" "one\n"))
         (others (make-temp-file (expand-file-name "others-" agent-workspace-remote-test-tmp) t))
         (there (lambda (name script)
                  (agent-workspace-remote-test-run--on-machine
                   machine (format "cd .cache/agent-workspace-remote/clones/%s-*/worktrees/%s-*/files && %s" name name script))))
         (call (lambda (&rest args)
                 (apply #'agent-workspace-remote-test-worktree--call machine dir (append args (list "--others" others))))))
    (agent-workspace-remote-test-ends
     (agent-workspace-remote-test-worktree--call machine dir "send" "--on" "heavy" "--others" (concat others "/none")) 0)
    (dolist (name '("other-a" "other-b"))
      (agent-workspace-remote-test-run--git (agent-workspace-remote-test-crew--repository name) "worktree" "add" "--quiet" "-b" "agent"
                                            (expand-file-name name others)))
    (agent-workspace-remote-test-run--write others "a-file" "" "a-folder/x" "x")
    (cl-flet ((file (name) (with-temp-buffer (insert-file-contents (expand-file-name name others)) (buffer-string))))
      (let ((sent (funcall call "send" "--on" "heavy")))
        (agent-workspace-remote-test-ends sent 0)
        (should (string-match-p "\\`buildbox:[^\n]+\n\\'" (plist-get sent :out))))
      (dolist (name '("other-a" "other-b"))
        (funcall there name "echo there >>one && git -c user.name=T -c user.email=t@example.com commit -qam There"))
      (agent-workspace-remote-test-run--write others "other-a/one" "here\n")
      (let ((back (funcall call "bring")))
        (agent-workspace-remote-test-ends back 1 "other-a, the worktree of another repository in .*, didn't come back:")
        (should-not (string-search "other-b, " (plist-get back :err))))
      (should (equal (file "other-a/one") "here\n"))
      (should (equal (file "other-b/one") "other-b\nthere\n"))
      ;; Given up, all of it: the files here count.
      (agent-workspace-remote-test-ends (funcall call "give-up") 0
                                       "\\`agent-workspace-remote: given up: what buildbox has of .*/other-a that isn't back.*\n\\'")
      (agent-workspace-remote-test-ends (funcall call "send" "--on" "heavy") 0)
      (should (equal (funcall there "other-a" "cat one") "here"))
      ;; Gone here: removed there, unless its work isn't back.
      (funcall there "other-b" "echo more >>one")
      (dolist (name '("other-a" "other-b")) (delete-directory (expand-file-name name others) t))
      (let ((said (plist-get (funcall call "send" "--machine" "buildbox" "--bring") :err)))
        (should (string-match-p "removed the copy of .*/other-a, a folder that is gone" said))
        (should (string-match-p "kept the worktree of .*/other-b, a folder that is gone: it has work that isn't back" said)))
      (should (equal (funcall there "other-b" "cat one") "other-b\nthere\nmore")))))

(provide 'agent-workspace-remote-repositories-tests)
;;; agent-workspace-remote-repositories-tests.el ends here
