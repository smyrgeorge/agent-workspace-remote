;;; agent-workspace-remote-shared-limits-tests.el --- Tests for Agent workspace remote: the limits of a shared machine  -*- lexical-binding: t; -*-

;;; Commentary:

;; Of a machine whose users share one folder of places: its admin's limits and the
;; project's, the lower of which applies; limits that are wrong; and a folder that
;; can't be counted in, refused and never passed over.  On containers.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)
(require 'agent-workspace-remote-test-shared)

;; ====== THE LIMITS ======

(defconst agent-workspace-remote-shared-limits-tests--table
  ;; limits, crew.json, how many, whose.
  '((2 4 2 ", the machine's limit") (2 1 1 "") (2 nil 2 ", the machine's limit") (nil 3 3 "") (nil nil nil ""))
  "Which limit applies: docs/machines.md's table.")

(ert-deftest agent-workspace-remote-shared-limits/of-jobs ()
  "The lower of the limits applies to the jobs, 1 without any.
Root's tickets count.  The job that waits has its place once one is free."
  (agent-workspace-remote-test-shared--with (machine nil maria nil)
    (let ((dir (agent-workspace-remote-test-run--repository "app" "a" "a")))
      (agent-workspace-remote-test-shared--go machine "job")
      (pcase-dolist (`(,limit ,own ,most ,whose) agent-workspace-remote-shared-limits-tests--table)
        (let* ((project (apply #'agent-workspace-remote-test-shared--project (and own (list :max_jobs own))))
               (most (or most 1))
               job)
          ;; Blank lines and remarks are passed over; the last has no newline.
          (agent-workspace-remote-test-shared--limits machine (and limit (format "# ours\n\nmax_jobs %d" limit)))
          (agent-workspace-remote-test-shared--hold machine "jobs" most)
          (setq job (agent-workspace-remote-test-shared--start maria project "job" dir))
          (agent-workspace-remote-test-shared--says
           job (format "waiting for a place (max_jobs %d%s): root (from 2027-01-02 10:02)" most whose))
          (let ((listed (plist-get (agent-workspace-remote-test-shared--command maria project "machines" "--jobs") :out)))
            (if limit
                (should (string-match-p (format "\\`buildbox: .*\n  limits max_jobs %d\n  runs " most) listed))
              (should-not (string-search "\n  limits " listed))))
          (agent-workspace-remote-test-shared--hold machine "jobs" (1- most))
          (agent-workspace-remote-test-shared--ends job 0)))
      ;; Changed while a job waits.
      (agent-workspace-remote-test-shared--limits machine "max_jobs 1\n")
      (agent-workspace-remote-test-shared--hold machine "jobs" 1)
      (let ((job (agent-workspace-remote-test-shared--start
                  maria (agent-workspace-remote-test-shared--project :max_jobs 2) "job" dir)))
        (agent-workspace-remote-test-shared--says job "(max_jobs 1, the machine's limit)")
        (agent-workspace-remote-test-shared--limits machine "max_jobs 2\n")
        (agent-workspace-remote-test-shared--ends job 0)))))

(ert-deftest agent-workspace-remote-shared-limits/of-agents ()
  "The lower of the limits applies to the agents, none without any."
  (agent-workspace-remote-test-shared--with (machine nil maria nil)
    (let ((path (agent-workspace-remote-test-machine-path maria)))
      (agent-workspace-remote-test-shared--go machine "ada")
      (pcase-dolist (`(,limit ,own ,most ,whose) agent-workspace-remote-shared-limits-tests--table)
        (let ((project (apply #'agent-workspace-remote-test-shared--project (and own (list :max_agents own)))))
          (agent-workspace-remote-test-shared--limits machine (and limit (format "max_agents %d\n" limit)))
          (agent-workspace-remote-test-shared--hold machine "agents/jobs" (or most 5))
          (when most
            (should (string-search
                     (format "buildbox: no place for an agent (max_agents %d%s): root (from 2027-01-02 10:02)" most whose)
                     (agent-workspace-remote-test-shared--ends
                      (agent-workspace-remote-test-shared--agent path project "ada") 125)))
            (agent-workspace-remote-test-shared--hold machine "agents/jobs" (1- most)))
          (when limit
            (should (string-match-p
                     (format "\\`buildbox: .*\n  limits max_jobs 1, max_agents %d\n" most)
                     (plist-get (agent-workspace-remote-test-shared--command maria project "machines" "--jobs") :out)))
            (should (equal (format "0 %d" limit)
                           (cdr (assoc "limits" (agent-workspace-remote-test-shared--watched maria project))))))
          (agent-workspace-remote-test-shared--ends
           (agent-workspace-remote-test-shared--agent path project "ada") 0))))))

(ert-deftest agent-workspace-remote-shared-limits/wrong ()
  "Limits that are wrong, or can't be read: no job and no agent starts.
What's wrong is said, and nothing in the file is run."
  (agent-workspace-remote-test-shared--with (machine nil maria nil)
    (let ((project (agent-workspace-remote-test-shared--project))
          (path (agent-workspace-remote-test-machine-path maria))
          (dir (agent-workspace-remote-test-run--repository "app" "a" "a"))
          (limits "/var/lib/agent-workspace-remote/limits"))
      (agent-workspace-remote-test-shared--go machine "job")
      (cl-flet ((refused (why)
                  (let ((why (concat limits " " why)))
                    (should (string-search why (agent-workspace-remote-test-shared--ends
                                                (agent-workspace-remote-test-shared--start maria project "job" dir) 125)))
                    (should (string-search why (agent-workspace-remote-test-shared--ends
                                                (agent-workspace-remote-test-shared--agent path project "job") 125))))))
        (pcase-dolist (`(,text . ,why)
                       '(("max_jobs 2\nmax_job 1\n" . "has an unknown key, max_job (known: max_jobs, max_agents)")
                         ("max_jobs 0\n" . "has max_jobs \"0\", which isn't a whole number above 0")
                         ("max_agents two" . "has max_agents \"two\", which isn't a whole number above 0")
                         ("max_jobs $(touch /tmp/x)\n" . "has max_jobs \"$(touch /tmp/x)\", which isn't")
                         ("max_jobs\n" . "has max_jobs \"\", which isn't")
                         ("max_jobs 1234567890\n" . "has max_jobs \"1234567890\", which isn't")
                         ("max_jobs 2\nmax_jobs 9\n" . "has max_jobs twice")))
          (agent-workspace-remote-test-shared--limits machine text)
          (refused why))
        (agent-workspace-remote-test-shared--limits machine "max_jobs 1\n")
        (agent-workspace-remote-test-shared--root machine "chmod 600 \"$1\"" limits)
        (refused "can't be read"))
      (should (equal "" (agent-workspace-remote-test-shared--root machine "ls /tmp/x 2>/dev/null; :")))
      (should-not (agent-workspace-remote-test-shared--names machine))
      (should-not (agent-workspace-remote-test-shared--names machine "agents/jobs")))))

;; ====== A FOLDER THAT CAN'T BE COUNTED IN ======

(defun agent-workspace-remote-shared-limits-tests--dead (machine)
  "Put the ticket of a dead job and of a dead agent on MACHINE."
  (agent-workspace-remote-test-shared--root
   machine "for kind in jobs agents/jobs; do printf 'dead\\n1.a\\n\\n\\nrunning\\n1\\n\\n' >\"$1/$kind/1.DEAD\"; done"
   agent-workspace-remote-test-shared--folder))

(defun agent-workspace-remote-shared-limits-tests--refused (machine account why)
  "Neither a job nor an agent of ACCOUNT's starts on MACHINE, for WHY, a regexp.
None counts at home instead, and no ticket goes.  The machine's figures are
still read, and why its jobs aren't."
  (let ((project (agent-workspace-remote-test-shared--project))
        (dir (agent-workspace-remote-test-run--repository "app" "a" "a")))
    (dolist (process (list (agent-workspace-remote-test-shared--start account project "job" dir)
                           (agent-workspace-remote-test-shared--agent
                            (agent-workspace-remote-test-machine-path account) project "job")))
      (should (string-match-p why (agent-workspace-remote-test-shared--ends process 125))))
    (dolist (operation '("output" "cancel"))
      (agent-workspace-remote-test-ends
       (agent-workspace-remote-test-shared--command account project operation "DEAD" "--machine" "buildbox") 125 why))
    (let ((run (agent-workspace-remote-test-shared--command account project "machines" "--jobs")))
      (should (equal 125 (plist-get run :status)))
      (should (string-match-p (concat "its jobs can't be listed (exit status 1)\n  " why) (plist-get run :out)))
      (should (string-search "not listed: buildbox" (plist-get run :err))))
    (let ((said (agent-workspace-remote-test-shared--watched account project)))
      (should (string-match-p why (cdr (assoc "unlisted" said))))
      (should (assoc "memory" said))
      (should-not (or (assoc "job" said) (assoc "agent" said)))
      (should (equal "end" (caar (last said)))))
    (dolist (kind '("jobs" "agents/jobs"))
      (should (equal '("1.DEAD") (agent-workspace-remote-test-shared--names machine kind))))))

(ert-deftest agent-workspace-remote-shared-limits/no-access ()
  "A user who can't write in the jobs' folder, or in the agents'."
  (agent-workspace-remote-test-shared--with (machine nil maria olga)
    (agent-workspace-remote-shared-limits-tests--dead machine)
    (agent-workspace-remote-shared-limits-tests--refused
     machine olga "olga can't read and write in the folder /var/lib/agent-workspace-remote/jobs, .*ask the machine's admin for access")
    (agent-workspace-remote-test-shared--root machine "chmod 750 \"$1/agents/jobs\"" agent-workspace-remote-test-shared--folder)
    (agent-workspace-remote-shared-limits-tests--refused
     machine maria "maria can't read and write in the folder /var/lib/agent-workspace-remote/agents/jobs, ")))

(ert-deftest agent-workspace-remote-shared-limits/hidden-processes ()
  "A machine that hides its other users' processes, which would look dead."
  ;; Where Docker uses AppArmor (Ubuntu), a container's profile denies mounts,
  ;; and `exec --privileged' keeps that profile.
  (agent-workspace-remote-test-shared--with
      ((machine nil "--cap-add" "SYS_ADMIN" "--security-opt" "apparmor=unconfined") nil maria nil)
    (agent-workspace-remote-shared-limits-tests--dead machine)
    (agent-workspace-remote-test-machine-docker
     "exec" "--privileged" (plist-get machine :id) "mount" "-o" "remount,hidepid=2" "/proc")
    (agent-workspace-remote-shared-limits-tests--refused
     machine maria "the processes of its other users are hidden (/proc is mounted with hidepid)")))

(provide 'agent-workspace-remote-shared-limits-tests)
;;; agent-workspace-remote-shared-limits-tests.el ends here
