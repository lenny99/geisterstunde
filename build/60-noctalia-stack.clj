#!/usr/bin/env bb

;; Noctalia desktop family.
;;
;; Installs Noctalia (the shell), Umbriel (the compositor), Luciole (the file
;; manager and file picker), Noctalia Greeter, and the Umbriel portal, then
;; makes Noctalia Greeter the display manager's login screen.
;;
;; Noctalia and greetd come from Fedora. Umbriel, Luciole, Noctalia Greeter and
;; xdg-desktop-portal-umbriel are only packaged in Terra, so this phase adds
;; Terra as a build-time source and removes it again before the image ships.
;; 90-cleanup.sh fails the build if any third-party repository is still enabled.
;;
;; Run with --dry-run to print every command and generated file without
;; executing anything. The Containerfile runs it without arguments.

(require '[babashka.fs :as fs]
         '[babashka.process :as p]
         '[clojure.string :as str])

;; ---------------------------------------------------------------------------
;; Configuration
;; ---------------------------------------------------------------------------

(def terra-repo
  "https://repos.fyralabs.com/terra$releasever")

;; Installed before Terra is added, so a name that exists in both repositories
;; resolves to Fedora's version.
(def fedora-packages
  ["greetd"
   "greetd-selinux"
   "wlroots"
   "xwayland-satellite"
   "kitty"
   "xdg-terminal-exec"
   "xdg-desktop-portal"
   "xdg-desktop-portal-gtk"
   "gnome-keyring"
   "accountsservice"
   "slurp"
   "wl-clipboard"
   "brightnessctl"
   "playerctl"
   "ddcutil"
   ;; power-profiles-daemon is deliberately absent: the Silverblue base ships
   ;; tuned-ppd, which provides the same ppd-service D-Bus API and conflicts
   ;; with the power-profiles-daemon RPM.
   "upower"
   "git"
   "gvfs"
   "gvfs-smb"
   "glib-networking"
   "ffmpegthumbnailer"
   "poppler-utils"
   "glycin-loaders"
   "7zip"
   "adwaita-icon-theme"
   "hicolor-icon-theme"
   "xdg-user-dirs"
   "xdg-utils"
   "sound-theme-freedesktop"])

(def terra-packages
  ["noctalia-nightly"
   "umbriel-nightly"
   "luciole-nightly"
   "noctalia-greeter"
   "xdg-desktop-portal-umbriel-nightly"
   ;; Available from Terra, not Fedora 44. Noctalia's screen recorder.
   "gpu-screen-recorder"])

(def greeter-user "greetd")
(def greeter-session "umbriel")

;; ---------------------------------------------------------------------------
;; Process and filesystem helpers
;; ---------------------------------------------------------------------------

(def dry-run? (atom false))

(defn run
  [& args]
  (if @dry-run?
    (println (str/join " " args))
    (try
      (apply p/shell {:out :inherit :err :inherit} args)
      (catch Exception e
        (println "Command failed:" (str/join " " args))
        (throw e)))))

(defn run-status
  "Run a command whose failure is not fatal and return its exit status."
  [& args]
  (if @dry-run?
    (do (println (str/join " " args)) 0)
    (:exit (apply p/shell {:out :inherit :err :inherit :continue true} args))))

(defn installed?
  [package]
  (if @dry-run?
    true
    (zero? (:exit (p/shell {:out :string :err :string :continue true}
                            "rpm" "-q" package)))))

(defn user-exists?
  [user]
  (if @dry-run?
    true
    (zero? (:exit (p/shell {:out :string :err :string :continue true}
                            "getent" "passwd" user)))))

(defn group-exists?
  [group]
  (if @dry-run?
    true
    (zero? (:exit (p/shell {:out :string :err :string :continue true}
                            "getent" "group" group)))))

(defn write-file
  [path content]
  (if @dry-run?
    (println (str "write " path "\n" content))
    (do
      (fs/create-dirs (fs/parent path))
      (spit path content))))

(defn getent-group
  [group]
  (let [result (p/shell {:out :string :err :string :continue true}
                        "getent" "group" group)]
    (when (zero? (:exit result))
      (str/trim (:out result)))))

(defn group-in-etc?
  [group]
  (some #(str/starts-with? % (str group ":"))
        (fs/read-all-lines "/etc/group")))

(defn add-group-member!
  "Add a user to a system group.

  Fedora Atomic resolves system groups from /usr/lib/group through
  nss-altfiles. usermod silently does nothing for a group that is not in
  /etc/group, so write a local override with the system GID and the existing
  members instead. A group already in /etc/group takes the normal usermod path."
  [user group]
  (if (group-in-etc? group)
    (run "usermod" "-aG" group user)
    (let [[name _ gid members] (str/split (getent-group group) #":" 4)
          members (if (str/blank? (or members ""))
                    user
                    (str members "," user))]
      (spit "/etc/group" (str name ":x:" gid ":" members "\n") :append true)
      (println (str "Added " user " to " group " via the /etc/group override")))))

;; ---------------------------------------------------------------------------
;; Generated configuration
;; ---------------------------------------------------------------------------

(defn greetd-config
  []
  (str "[terminal]\n"
       "vt = 1\n"
       "\n"
       "[default_session]\n"
       "command = \"/usr/bin/noctalia-greeter-session -- --session "
       greeter-session "\"\n"
       "user = \"" greeter-user "\"\n"))

(defn enable-umbriel-unit
  "Uncomment the Umbriel WantedBy line in Noctalia's shipped service template."
  [unit]
  (let [enabled (str/replace unit
                             #"(?m)^# WantedBy=umbriel-session\.target$"
                             "WantedBy=umbriel-session.target")]
    (when-not (re-find #"(?m)^WantedBy=umbriel-session\.target$" enabled)
      (throw (ex-info "noctalia.service has no umbriel-session.target WantedBy line"
                      {})))
    enabled))

;; ---------------------------------------------------------------------------
;; Phases
;; ---------------------------------------------------------------------------

(defn install-fedora-packages
  []
  (println "::group:: Install Fedora desktop packages")
  (apply run "dnf5" "install" "-y" fedora-packages)
  (println "::endgroup::"))

(defn install-terra-packages
  []
  (println "::group:: Install the Noctalia family from Terra")
  (run "dnf5" "install" "-y"
       "--nogpgcheck"
       "--repofrompath" (str "terra," terra-repo)
       "terra-release")
  (apply run "dnf5" "install" "-y" terra-packages)

  ;; Terra is a build-time source only. Remove the release package (and the
  ;; GPG key package it pulled in) so the shipped image has no live third-party
  ;; repository. 90-cleanup.sh enforces the same boundary.
  (when (installed? "terra-release")
    (run "dnf5" "remove" "-y" "terra-release"))
  (when (installed? "terra-gpg-keys")
    (run "dnf5" "remove" "-y" "terra-gpg-keys"))
  (when (and (not @dry-run?)
             (fs/exists? "/etc/yum.repos.d/terra.repo"))
    (throw (ex-info "Terra repository file survived removal" {})))
  (println "::endgroup::"))

(defn configure-session
  []
  (println "::group:: Configure Noctalia Greeter and the Noctalia session")

  ;; The greetd RPM creates the user through sysusers. Run sysusers explicitly
  ;; if a future packaging change makes that scriptlet a no-op, then fail rather
  ;; than shipping a greeter that cannot start.
  (when-not (user-exists? greeter-user)
    (run "systemd-sysusers" "/usr/lib/sysusers.d/greetd.conf"))
  (when-not (user-exists? greeter-user)
    (throw (ex-info (str greeter-user " user was not created") {})))

  ;; Noctalia Greeter runs its own wlroots compositor, so it needs the device
  ;; groups. render is optional on systems that do not define the group.
  (let [groups (filter group-exists? ["video" "input" "render"])]
    (doseq [group groups]
      (if @dry-run?
        (println (str "add " greeter-user " to group " group
                      " (usermod for local groups, /etc/group override for nss-altfiles groups)"))
        (add-group-member! greeter-user group))))

  (write-file "/etc/greetd/config.toml" (greetd-config))

  ;; Noctalia ships the unit as a template with one WantedBy line per supported
  ;; compositor. Umbriel runs as a systemd user service, so enabling the unit
  ;; before graphical-session.target keeps Noctalia ready for systray clients.
  (let [asset "/usr/share/noctalia/assets/noctalia.service"]
    (if @dry-run?
      (println (str "install " asset
                    " -> /usr/lib/systemd/user/noctalia.service"
                    " (WantedBy=umbriel-session.target)"))
      (write-file "/usr/lib/systemd/user/noctalia.service"
                  (enable-umbriel-unit (slurp asset)))))
  (println "::endgroup::"))

(defn enable-services
  []
  (println "::group:: Switch the display manager to Noctalia Greeter")
  ;; GDM is disabled, not masked: if greetd fails, a TTY can recover with
  ;; `systemctl start gdm`. The GNOME session itself stays available in the
  ;; greeter's session list.
  (run-status "systemctl" "disable" "gdm.service")
  (run "systemctl" "enable" "greetd.service")
  (run "systemctl" "set-default" "graphical.target")
  (run "systemctl" "--global" "enable" "noctalia.service")
  (println "::endgroup::"))

(defn main
  [& args]
  (reset! dry-run? (boolean (some #{"--dry-run"} args)))
  (when @dry-run?
    (println "DRY RUN: no commands will run and no files will be written"))

  (install-fedora-packages)
  (install-terra-packages)
  (configure-session)
  (enable-services)
  (println (str "Noctalia desktop stack installed. "
                "Log in through Noctalia Greeter and choose Umbriel.")))

(apply main *command-line-args*)
