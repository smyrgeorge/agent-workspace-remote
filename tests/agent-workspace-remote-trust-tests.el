;;; agent-workspace-remote-trust-tests.el --- Tests for Agent workspace remote: the machines you trust  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-remote-trust.el: what's trusted, for which project and as
;; which entry, the command that trusts a machine, and the question in the
;; crew's Activity panel.  The jobs that wait: agent-workspace-remote-request-tests.el.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)

(ert-deftest agent-workspace-remote-trust/an-entry-of-a-project ()
  "A machine is trusted for one project, and as its entry is.
Any change in the entry takes it back; the same entry in another order of
keys is the same."
  (let* ((entry '(:host "b" :labels ["linux" "heavy"] :max_jobs 1 :timeout_minutes 30))
         (project (agent-workspace-remote-test-project `(:b ,entry :c ,entry)))
         (other (agent-workspace-remote-test-project `(:b ,entry))))
    (cl-flet ((trusted (project name)
                (agent-workspace-remote--trusted-p project (agent-workspace-remote-test-machine-of project name))))
      (should-not (trusted project "b"))
      (agent-workspace-remote-test-trust project "b")
      (should (trusted project "b"))
      (should-not (trusted project "c"))
      (should-not (trusted other "b"))
      (agent-workspace-remote-test-list
       project '(:b (:timeout_minutes 30 :labels ["linux" "heavy"] :max_jobs 1 :host "b")))
      (should (trusted project "b"))
      (dolist (change '((:host "x") (:labels ["linux"]) (:labels ["heavy" "linux"]) (:max_jobs 2) (:max_agents 1) (:timeout_minutes 31)))
        (agent-workspace-remote-test-list project `(:b (,@change ,@entry)))
        (should (equal (list change nil) (list change (trusted project "b")))))
      (agent-workspace-remote-test-list project '(:b (:host "b" :labels ["linux" "heavy"])))
      (should-not (trusted project "b"))
      ;; The entry it has now in place of the old one, which is asked again.
      (agent-workspace-remote-test-trust project "b")
      (should (trusted project "b"))
      (agent-workspace-remote-test-list project `(:b ,entry))
      (should-not (trusted project "b")))))

(ert-deftest agent-workspace-remote-trust/trusted-before-max-agents ()
  "The hash of an entry without max_agents is the one it had before there was one."
  (should (equal (agent-workspace-remote--hash '(:name "b" :host "b" :labels ("linux" "heavy") :max-jobs 1 :max-agents nil
                                                 :timeout-minutes nil))
                 (secure-hash 'sha256 "[\"b\",[\"linux\",\"heavy\"],1,null]"))))

(ert-deftest agent-workspace-remote-trust/a-file-that-isnt-ours ()
  "A trust file that can't be read trusts nothing, says so, and is kept."
  (let ((agent-workspace-remote--trust-file (agent-workspace-remote-test-tmp-file "wrong/trusted.eld"))
        (project (agent-workspace-remote-test-project '(:b (:host "b")))))
    (dolist (text '("((\"/p/\" \"b\"" "trusted" "(b)" ""))
      (write-region text nil agent-workspace-remote--trust-file nil 'silent)
      (should-error (agent-workspace-remote-test-trust project "b") :type 'user-error)
      (should (equal (with-temp-buffer
                       (insert-file-contents agent-workspace-remote--trust-file)
                       (buffer-string))
                     text)))))

(ert-deftest agent-workspace-remote-trust/the-command ()
  "M-x agent-workspace-remote-trust shows the entry, and trusts it on yes.
It offers the machines not trusted yet, of a worktree's project too."
  (let* ((project (agent-workspace-remote-test-project
                   '(:b (:host "far" :labels ["heavy"] :max_jobs 1) :c (:host "c"))))
         (worktree (concat (directory-file-name project) "-worktree"))
         (default-directory project)
         (agent-workspace-remote--trust-file (agent-workspace-remote-test-tmp-file "command/trusted.eld"))
         offered asked)
    (agent-workspace-remote-test-machine-call "git" "worktree" "add" "--quiet" worktree)
    (cl-letf* ((yes nil)
               ((symbol-function 'completing-read)
                (lambda (_prompt names &rest _) (setq offered names) (car names)))
               ((symbol-function 'yes-or-no-p) (lambda (prompt) (setq asked prompt) yes)))
      (should-error (call-interactively #'agent-workspace-remote-trust) :type 'user-error)
      (should (equal offered '("b" "c")))
      (should (string-match-p "machine b (host far, label heavy, max_jobs 1)" asked))
      (should-not (string-match-p "changed" asked))
      (should-not (agent-workspace-remote--trusted))
      (setq yes t)
      (let ((default-directory (file-name-as-directory worktree)))
        (call-interactively #'agent-workspace-remote-trust))
      (should (agent-workspace-remote--trusted-p project (agent-workspace-remote-test-machine-of project "b")))
      (call-interactively #'agent-workspace-remote-trust)
      (should (equal offered '("c")))
      (should (string-match-p "You trust each machine"
                              (cadr (should-error (call-interactively #'agent-workspace-remote-trust)))))
      (agent-workspace-remote-test-list project '(:b (:host "farther")))
      (call-interactively #'agent-workspace-remote-trust)
      (should (string-match-p "host farther.*changed since" asked))
      (agent-workspace-remote-test-list project '(:b (:port 1)))
      (should (string-match-p "lists no machine.*\n.*\"b\" isn't used"
                              (cadr (should-error (call-interactively #'agent-workspace-remote-trust))))))))

(ert-deftest agent-workspace-remote-trust/one-question-for-the-same-answer ()
  "Jobs that need the same answer share a question, answered for all.
It closes by itself once no job waits, or the entry is another."
  (let* ((project (agent-workspace-remote-test-project '(:b (:host "b"))))
         (dirs (list (make-temp-file "job" t) (make-temp-file "job" t)))
         (told nil))
    (cl-flet ((ask (dir)
                (agent-workspace-remote--trust-ask
                 project (agent-workspace-remote-test-machine-of project "b") dir
                 (lambda (why) (push (or why 'trusted) told))))
              (stands () (let ((question (car (agent-workspace-questions project))))
                           (funcall (plist-get question :stands) nil))))
      (agent-workspace-remote-test-with-crew project
        (mapc #'ask dirs)
        (should (= (length (agent-workspace-questions project)) 1))
        (should (seq-every-p #'agent-workspace-remote-waits-p dirs))
        (should-not (agent-workspace-remote-waits-p "/no/such/job"))
        (should (stands))
        (agent-workspace-question-answer (plist-get (car (agent-workspace-questions project)) :id) "Refuse")
        (should (equal told '("the user refused the machine b" "the user refused the machine b")))
        (should-not (agent-workspace-remote--trusted-p project (agent-workspace-remote-test-machine-of project "b")))
        (should-not (seq-some #'agent-workspace-remote-waits-p dirs))
        ;; Asked again; the entry changes, then the job is stopped.
        (ask (car dirs))
        (should (stands))
        (agent-workspace-remote-test-list project '(:b (:host "x")))
        (should-not (stands))
        (agent-workspace-remote-test-list project '(:b (:host "b")))
        (delete-directory (car dirs) t)
        (should-not (stands))
        ;; Trusted all the same, should you still say yes.
        (agent-workspace-question-answer (plist-get (car (agent-workspace-questions project)) :id) "Trust it")
        (should (eq (car told) 'trusted))
        (should (agent-workspace-remote--trusted-p project (agent-workspace-remote-test-machine-of project "b")))
        ;; Its crew closed: nobody would answer.
        (agent-workspace-remote-test-list project '(:b (:host "y")))
        (ask (cadr dirs))
        (should (agent-workspace-remote-waits-p (cadr dirs)))
        (cl-letf (((symbol-function 'agent-workspace-crews) #'ignore))
          (should-not (agent-workspace-remote-waits-p (cadr dirs))))))))

(provide 'agent-workspace-remote-trust-tests)
;;; agent-workspace-remote-trust-tests.el ends here
