;;; agent-workspace-remote-places-tests.el --- Tests for Agent workspace remote: how many jobs at once  -*- lexical-binding: t; -*-

;;; Commentary:

;; A machine runs at most max_jobs jobs at once: the others wait for a place on
;; any machine with the label, in the order they came, and a place is free
;; again however its job ended.  And `machines --jobs'.  On containers.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)

(defun agent-workspace-remote-test-places--project (&rest machines)
  "A project that lists MACHINES, as JSON has them, each trusted."
  (let ((project (agent-workspace-remote-test-project machines)))
    (cl-loop for (key) on machines by #'cddr
             do (agent-workspace-remote-test-trust project (substring (symbol-name key) 1)))
    project))

(defun agent-workspace-remote-test-places--buildbox (&optional max-jobs)
  "A project that lists buildbox, trusted, with MAX-JOBS if it's non-nil."
  (agent-workspace-remote-test-places--project
   :buildbox `(:host "buildbox" :labels ["heavy"] ,@(and max-jobs (list :max_jobs max-jobs)))))

(defun agent-workspace-remote-test-places--start (path project name &optional dir)
  "Start a job of PROJECT, NAME, with PATH: it says NAME and goes on.
It ends once the file NAME-go is in the machine's home folder.  DIR: the
folder it sends, one of its own without."
  (agent-workspace-remote-test-command-start
   path (or dir (agent-workspace-remote-test-run--repository name "a" "a"))
   "run" "--project" project "--on" "heavy" "--"
   "sh" "-c" "echo \"$0\"; echo \"$0\" >>~/order; until [ -e ~/\"$0-go\" ]; do sleep 0.1; done" name))

(defun agent-workspace-remote-test-places--go (machine &rest names)
  "Let the jobs NAMES on MACHINE end."
  (dolist (name names) (agent-workspace-remote-test-run--on-machine machine "touch \"$1-go\"" name)))

(defun agent-workspace-remote-test-places--waits (process why)
  "Wait until PROCESS, a job started, says WHY it waits, a regexp."
  (agent-workspace-remote-test-wait
   (lambda () (string-match-p why (agent-workspace-remote-test-command-err process)))
   (format "The job didn't say %s" why)))

(defun agent-workspace-remote-test-places--ran (process)
  "PROCESS, a job started, ends with 0; what it said on stderr."
  (let ((end (agent-workspace-remote-test-command-end process)))
    (should (equal (list 0 (plist-get end :err)) (list (plist-get end :status) (plist-get end :err))))
    (plist-get end :err)))

(defun agent-workspace-remote-test-places--order (machine)
  "The names of the jobs that ran on MACHINE, in the order they began."
  (split-string (agent-workspace-remote-test-run--on-machine machine "cat order") "\n" t))

;; ====== ONE MACHINE ======

(ert-deftest agent-workspace-remote-places/one-at-a-time-in-order ()
  "Without max_jobs, one job: the others wait, say why, and go in order.
One whose project allows more passes none that waits.  One interrupted while it
waits is out of the queue, and `machines --jobs' has them all."
  (agent-workspace-remote-test-with-machine machine
    (let* ((path (agent-workspace-remote-test-machine-path machine))
           (project (agent-workspace-remote-test-places--buildbox))
           (other (agent-workspace-remote-test-places--buildbox 9))
           (one (agent-workspace-remote-test-places--start path project "one")))
      (cl-flet ((jobs ()
                  (let ((run (agent-workspace-remote-test-command-on machine project "machines" "--jobs")))
                    (agent-workspace-remote-test-ends run 0)
                    (plist-get run :out))))
        (agent-workspace-remote-test-run--says one "one\n")
        (let ((two (agent-workspace-remote-test-places--start path project "two")) out three wide)
          (agent-workspace-remote-test-places--waits
           two "^agent-workspace-remote: buildbox: waiting for a place (max_jobs 1): sh -c echo .* one (from 20[-0-9]+ [0-9:]+) in /.*/one$")
          (setq out (agent-workspace-remote-test-places--start path project "out"))
          (agent-workspace-remote-test-places--waits out "/one; 1 job waits before this one$")
          (setq three (agent-workspace-remote-test-places--start path project "three"))
          (agent-workspace-remote-test-places--waits three "(max_jobs 1): .*/one; 2 jobs wait before this one$")
          (setq wide (agent-workspace-remote-test-places--start path other "wide"))
          (agent-workspace-remote-test-places--waits wide "(max_jobs 9): .*/one; 3 jobs wait before this one$")
          (let ((listed (split-string (jobs) "\n" t)))
            (should (equal (car listed) "buildbox: 1 running, 4 waiting"))
            (cl-loop for line in (cdr listed)
                     for state in '("runs " "waits" "waits" "waits" "waits")
                     for name in '("one" "two" "out" "three" "wide")
                     do (should (string-match-p (format "^  %s  sh -c .* %s (from .*) in /.*/%s$" state name name) line))))
          (signal-process out 'TERM)
          (should (equal 130 (plist-get (agent-workspace-remote-test-command-end out) :status)))
          (should (string-prefix-p "buildbox: 1 running, 3 waiting\n" (jobs)))
          (agent-workspace-remote-test-places--go machine "one")
          (agent-workspace-remote-test-places--ran one)
          (agent-workspace-remote-test-run--says two "two\n")
          (agent-workspace-remote-test-places--go machine "two")
          (agent-workspace-remote-test-run--says three "three\n")
          (agent-workspace-remote-test-run--says wide "wide\n")
          (agent-workspace-remote-test-places--go machine "three" "wide")
          (mapc #'agent-workspace-remote-test-places--ran (list two three wide)))
        ;; The last beside the one before it, which it may overtake once both have a place.
        (should (member (agent-workspace-remote-test-places--order machine)
                        '(("one" "two" "three" "wide") ("one" "two" "wide" "three"))))
        (should (equal (jobs) "buildbox: no job\n"))))))

(ert-deftest agent-workspace-remote-places/listed-by-number ()
  "`machines --jobs' lists by the tickets' numbers, whatever the runs' names.
BusyBox's sort -n reads 4.e5ABCDEFGH as 400000."
  (agent-workspace-remote-test-with-machine machine
    (dolist (ticket '("4.e5ABCDEFGH" "5.ABCDEFGHIJ" "10.KLMNOPQRST"))
      (agent-workspace-remote-test-run--on-machine
       machine "mkdir -p \"$1\" && printf '%s\\ncopy\\nlaptop\\n/x\\nwaiting\\n1\\n\\n' \"$2\" >\"$1/$2\""
       ".cache/agent-workspace-remote/jobs" ticket)
      (agent-workspace-remote-test-machine-docker
       "exec" "--detach" "--user" "builder" (plist-get machine :id)
       "sh" "-c" "sleep 60; :" (concat "aw-remote-lock-" (file-name-extension ticket))))
    (let ((run (agent-workspace-remote-test-command-on
                machine (agent-workspace-remote-test-places--buildbox) "machines" "--jobs")))
      (agent-workspace-remote-test-ends run 0)
      (should (string-match-p "\\`buildbox: 0 running, 3 waiting\n.*  4\\.e5.*\n.*  5\\.A.*\n.*  10\\.K.*\n\\'"
                              (plist-get run :out))))))

(ert-deftest agent-workspace-remote-places/two-at-once ()
  "With max_jobs 2, two run and no third.
A second job of a folder that has one running keeps no place empty."
  (agent-workspace-remote-test-with-machine machine
    (let* ((path (agent-workspace-remote-test-machine-path machine))
           (project (agent-workspace-remote-test-places--buildbox 2))
           (dir (agent-workspace-remote-test-run--repository "same" "a" "a"))
           (one (agent-workspace-remote-test-places--start path project "one" dir))
           again two three)
      (agent-workspace-remote-test-run--says one "one\n")
      (setq again (agent-workspace-remote-test-places--start path project "again" dir))
      (agent-workspace-remote-test-places--waits again "waiting for another job of this folder to end: sh -c .* one (from")
      (setq two (agent-workspace-remote-test-places--start path project "two"))
      (agent-workspace-remote-test-run--says two "two\n")
      (setq three (agent-workspace-remote-test-places--start path project "three"))
      (agent-workspace-remote-test-places--waits three "(max_jobs 2): .*/same; .*/two; 1 job waits before this one$")
      (agent-workspace-remote-test-places--go machine "one")
      (agent-workspace-remote-test-run--says again "again\n")
      (sleep-for 3)
      (should (equal "" (with-current-buffer (process-buffer three) (buffer-string))))
      (agent-workspace-remote-test-places--go machine "again" "two" "three")
      (mapc #'agent-workspace-remote-test-places--ran (list one again two three)))))

(ert-deftest agent-workspace-remote-places/several-at-the-same-moment ()
  "Of jobs of different folders started at once, no two run together."
  (agent-workspace-remote-test-with-machine machine
    (let* ((path (agent-workspace-remote-test-machine-path machine))
           (project (agent-workspace-remote-test-places--buildbox))
           (runs (cl-loop repeat 5 collect
                          (agent-workspace-remote-test-command-start
                           path (agent-workspace-remote-test-run--repository "project" "a" "a")
                           "run" "--project" project "--on" "heavy" "--"
                           "sh" "-c" "mkdir ~/alone || exit 9; sleep 0.5; rmdir ~/alone"))))
      (mapc #'agent-workspace-remote-test-places--ran runs))))

;; ====== HOWEVER ITS JOB ENDED ======

(ert-deftest agent-workspace-remote-places/a-killed-jobs-place ()
  "A job killed, here and there, leaves its place to the next one."
  (agent-workspace-remote-test-with-machine machine
    (let* ((path (agent-workspace-remote-test-machine-path machine))
           (project (agent-workspace-remote-test-places--buildbox))
           (killed (agent-workspace-remote-test-places--start path project "killed")))
      (agent-workspace-remote-test-run--says killed "killed\n")
      (signal-process killed 'KILL)
      (agent-workspace-remote-test-machine-exec machine "pkill" "-9" "-u" "builder")
      (agent-workspace-remote-test-command-end killed)
      (agent-workspace-remote-test-places--go machine "next")
      (agent-workspace-remote-test-places--ran (agent-workspace-remote-test-places--start path project "next"))
      (should (equal "" (agent-workspace-remote-test-run--on-machine
                         machine "ls .cache/agent-workspace-remote/jobs"))))))

(ert-deftest agent-workspace-remote-places/a-killed-command-that-goes-on ()
  "A job whose command here alone was killed has its place until it ends there."
  (agent-workspace-remote-test-with-machine machine
    (let* ((path (agent-workspace-remote-test-machine-path machine))
           (project (agent-workspace-remote-test-places--buildbox))
           (killed (agent-workspace-remote-test-places--start path project "killed"))
           next)
      (agent-workspace-remote-test-run--says killed "killed\n")
      (signal-process killed 'KILL)
      (setq next (agent-workspace-remote-test-places--start path project "next"))
      (agent-workspace-remote-test-places--waits next "/killed$")
      ;; Longer than a connection without its command takes to end.
      (sleep-for 7)
      (should (equal "" (with-current-buffer (process-buffer next) (buffer-string))))
      (agent-workspace-remote-test-places--go machine "killed" "next")
      (agent-workspace-remote-test-places--ran next)
      (delete-process killed))))

(ert-deftest agent-workspace-remote-places/a-lost-jobs-place ()
  "A job whose connection was lost for good leaves its place to the next one."
  (agent-workspace-remote-test-with-machine started
    (let* ((machine (agent-workspace-remote-test-jobs--quick started))
           (path (agent-workspace-remote-test-machine-path machine))
           (project (agent-workspace-remote-test-places--buildbox))
           (lost (let ((process-environment (cons "AGENT_WORKSPACE_REMOTE_RECONNECT=10" process-environment)))
                   (agent-workspace-remote-test-places--start path project "lost"))))
      (agent-workspace-remote-test-run--says lost "lost\n")
      (agent-workspace-remote-test-jobs--network machine "down")
      (should (equal 125 (plist-get (agent-workspace-remote-test-command-end lost) :status)))
      (agent-workspace-remote-test-jobs--none-left machine "aw-remote-job-")
      (agent-workspace-remote-test-jobs--network machine "up")
      ;; The machine may take its connection for open still: 2 minutes unheard.
      (agent-workspace-remote-test-run--on-machine
       machine "touch -t 202001010000 .cache/agent-workspace-remote/jobs/*.* 2>/dev/null; :")
      (agent-workspace-remote-test-places--go machine "next")
      (agent-workspace-remote-test-places--ran (agent-workspace-remote-test-places--start path project "next")))))

(ert-deftest agent-workspace-remote-places/a-place-whose-connection-hangs ()
  "A job leaves its place as it ends, the connection that kept it hung or not.
The machine may take a lost one for open still."
  (agent-workspace-remote-test-with-machine machine
    (let ((job (agent-workspace-remote-test-places--start
                (agent-workspace-remote-test-machine-path machine) (agent-workspace-remote-test-places--buildbox) "job")))
      (agent-workspace-remote-test-run--says job "job\n")
      (agent-workspace-remote-test-machine-exec machine "pkill" "-STOP" "-f" "aw-remote-lock-")
      (agent-workspace-remote-test-places--go machine "job")
      (agent-workspace-remote-test-places--ran job)
      (should-not (equal "" (agent-workspace-remote-test-jobs--left machine "aw-remote-lock-")))
      (should (equal "" (agent-workspace-remote-test-run--on-machine
                         machine "ls .cache/agent-workspace-remote/jobs"))))))

;; ====== SEVERAL MACHINES ======

(ert-deftest agent-workspace-remote-places/the-first-that-is-free ()
  "Of two machines: the first with a free place, then the first that gets one.
A job that waits on both leaves the other's queue as it begins."
  (let ((one (agent-workspace-remote-test-machine-start "host-one"))
        two)
    (unwind-protect
        (let* ((path (plist-get (agent-workspace-remote-test-machine-ssh
                                 one (setq two (agent-workspace-remote-test-machine-start "host-two")))
                                :path))
               (project (agent-workspace-remote-test-places--project
                         :one '(:host "host-one" :labels ["heavy"]) :two '(:host "host-two" :labels ["heavy"])))
               (first (agent-workspace-remote-test-places--start path project "first"))
               second third)
          (agent-workspace-remote-test-run--says first "first\n")
          (setq second (agent-workspace-remote-test-places--start path project "second"))
          (agent-workspace-remote-test-run--says second "second\n")
          (should (equal "" (agent-workspace-remote-test-command-err second)))
          (should (equal '("first") (agent-workspace-remote-test-places--order one)))
          (should (equal '("second") (agent-workspace-remote-test-places--order two)))
          (setq third (agent-workspace-remote-test-places--start path project "third"))
          (agent-workspace-remote-test-places--waits third "one: waiting for a place (max_jobs 1): .*/first$")
          (agent-workspace-remote-test-places--waits third "two: waiting for a place (max_jobs 1): .*/second$")
          (agent-workspace-remote-test-places--go two "second")
          (agent-workspace-remote-test-run--says third "third\n")
          (should (equal '("second" "third") (agent-workspace-remote-test-places--order two)))
          (let ((run (agent-workspace-remote-test-command path project "machines" "--jobs")))
            (agent-workspace-remote-test-ends run 0)
            (should (string-match-p "\\`one: 1 running, 0 waiting\n.*/first\ntwo: 1 running, 0 waiting\n.*/third\n\\'"
                                    (plist-get run :out))))
          (agent-workspace-remote-test-places--go one "first")
          (agent-workspace-remote-test-places--go two "third")
          (mapc #'agent-workspace-remote-test-places--ran (list first second third)))
      (agent-workspace-remote-test-machine-remove one)
      (when two (agent-workspace-remote-test-machine-remove two)))))

(ert-deftest agent-workspace-remote-places/others-that-cant-take-it ()
  "The first machine full, one not trusted and one not reached: it's waited for.
Both said, nobody asked.  The machine lost meanwhile: 125, naming the label."
  (let ((one (agent-workspace-remote-test-machine-start "host-one")))
    (unwind-protect
        (let* ((path (plist-get (agent-workspace-remote-test-machine-ssh one) :path))
               (project (agent-workspace-remote-test-project
                         '(:one (:host "host-one" :labels ["heavy"]) :new (:host "host-new" :labels ["heavy"])
                           :far (:host "host-far" :labels ["heavy"]))))
               first second)
          (dolist (name '("one" "far")) (agent-workspace-remote-test-trust project name))
          (setq first (agent-workspace-remote-test-places--start path project "first"))
          (agent-workspace-remote-test-run--says first "first\n")
          (setq second (agent-workspace-remote-test-places--start path project "second"))
          (agent-workspace-remote-test-places--waits second "one: waiting for a place (max_jobs 1): .*/first$")
          (let ((said (agent-workspace-remote-test-command-err second)))
            (should (string-match-p "new: passed over, as you don't trust it yet" said))
            (should (string-match-p "far can't be reached over SSH" said)))
          (delete-process first)
          (agent-workspace-remote-test-machine-stop one)
          (agent-workspace-remote-test-ends (agent-workspace-remote-test-command-end second) 125
                                            "no machine with the label heavy is left to wait for"))
      (agent-workspace-remote-test-machine-remove one))))

(ert-deftest agent-workspace-remote-places/one-list-at-a-time ()
  "`machines' lists the copies or the jobs, not both: 125."
  (agent-workspace-remote-test-ends
   (agent-workspace-remote-test-command nil (agent-workspace-remote-test-run--project) "machines" "--copies" "--jobs")
   125 "--copies or --jobs, one at a time"))

(provide 'agent-workspace-remote-places-tests)
;;; agent-workspace-remote-places-tests.el ends here
