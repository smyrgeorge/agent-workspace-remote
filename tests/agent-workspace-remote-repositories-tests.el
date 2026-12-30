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
