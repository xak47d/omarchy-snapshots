#!/bin/bash
# Runs the privileged helper against stub commands, with its root check lifted
# from a temporary copy, so nothing here touches the system.
# Run: tests/admin.test.sh
here=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
sed '/^((EUID == 0))/d' "$here/bin/omarchy-snapshots-admin" >"$tmp/admin"
cat >"$tmp/bin/snapper" <<'E'
#!/bin/bash
case "$*" in
*list-configs*) echo '{"configs":[{"config":"root","subvolume":"/"}]}' ;;
*get-config*) echo '{"ALLOW_USERS":"alice"}' ;;
*) echo "snapper $*" >>"$LOG" ;;
esac
E
printf '#!/bin/bash\necho "systemctl $*" >>"$LOG"\n' >"$tmp/bin/systemctl"
chmod +x "$tmp/bin/"*
export LOG="$tmp/log" PATH="$tmp/bin:$PATH"
fails=0
check() { # name, expected exit (0/1), expected log text ("" = nothing may run), args...
  local name=$1 want=$2 text=$3 rc=0; shift 3
  : >"$LOG"; bash "$tmp/admin" "$@" >/dev/null 2>&1 || rc=1
  if [[ $rc == "$want" ]] && { [[ -z $text && ! -s $LOG ]] || { [[ -n $text ]] && grep -qF -- "$text" "$LOG"; }; }; then echo "ok - $name"
  else echo "FAIL - $name (rc=$rc, log: $(<"$LOG"))"; fails=1; fi
}
check "deletes a numbered snapshot" 0 "snapper -c root delete -- 3" delete root 3
check "never deletes the live system" 1 "" delete root 0
check "refuses a number range" 1 "" delete root 1-9
check "refuses an option as a config" 1 "" delete --root=/x 3
check "refuses an unknown config" 1 "" delete home 3
check "refuses units that aren't its own" 1 "" unit sshd.service
check "enables a snapshot timer" 0 "systemctl enable --now -- snapper-cleanup.timer" unit snapper-cleanup.timer
check "starts boot-sync, which can't be enabled" 0 "systemctl start -- omarchy-boot-sync.service" unit omarchy-boot-sync.service
check "keeps users who already had access" 0 "ALLOW_USERS=alice $(id -un)" grant root "$(id -un)"
check "passes a description as one argument" 0 "-d a; rm -rf /" create "a; rm -rf /" root
exit $fails
