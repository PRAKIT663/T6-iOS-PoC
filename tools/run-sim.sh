#!/bin/bash
# Runs the app's own tests in an iPhone simulator and prints its report and small pictures (base64) into the log.
set -uo pipefail
app="$1" id=com.prakit663.t6poc
udid="$(xcrun simctl list devices available -j | python3 -c '
import json,sys
d=json.load(sys.stdin)["devices"]
import re
c=[([int(n) for n in m[1].split("-")],k,x) for k,v in d.items() for m in [re.search(r"iOS-(\d+(?:-\d+)*)$",k)] if m for x in v if x["name"].startswith("iPhone")]
c.sort(key=lambda t:t[0]); print(c[-1][2]["udid"]); print(c[-1][1],c[-1][2]["name"],file=sys.stderr)')"
xcrun simctl boot "$udid"; xcrun simctl bootstatus "$udid" > /dev/null
xcrun simctl install "$udid" "$app" || exit 1
docs="$(xcrun simctl get_app_container "$udid" $id data)/Documents"
SIMCTL_CHILD_T6_AUTOTEST=1 xcrun simctl launch --stderr="$docs/stderr.txt" "$udid" $id
for i in $(seq 150); do grep -q DONE "$docs/report.txt" 2>/dev/null && break; sleep 2; done
echo "=== REPORT"; cat "$docs/report.txt"; echo; echo "=== PPC failures"; grep -c FAIL "$docs/ppc.txt"; head -20 "$docs/ppc.txt"
echo "=== stderr"; head -30 "$docs/stderr.txt"
pic() { rm -f /tmp/p.jpg; [ -f "$1" ] || return; sips -s format jpeg -s formatOptions 60 -Z 720 "$1" --out /tmp/p.jpg > /dev/null 2>&1 && { echo "=== PIC $2"; base64 -i /tmp/p.jpg; echo "=== END"; }; }
xcrun simctl io "$udid" screenshot /tmp/home.png > /dev/null 2>&1; pic /tmp/home.png home
pic "$docs/frame720.png" frame720
for fps in 30 60; do
  xcrun simctl terminate "$udid" $id 2>/dev/null
  SIMCTL_CHILD_T6_PLAY=720 SIMCTL_CHILD_T6_FPS=$fps xcrun simctl launch --stderr="$docs/stderr$fps.txt" "$udid" $id > /dev/null
  for i in $(seq 40); do [ -f "$docs/play$fps.txt" ] && break; sleep 2; done
  cat "$docs/play$fps.txt" 2>/dev/null || {
    head -20 "$docs/stderr$fps.txt"; echo "no play$fps.txt after 80 s: where the app is"
    pid="$(pgrep -x T6PoC | head -1)"; [ -n "$pid" ] && sample "$pid" 2 -file /tmp/s.txt > /dev/null 2>&1; grep -A45 'Call graph' /tmp/s.txt | cut -c1-200; }
  xcrun simctl io "$udid" screenshot /tmp/play.png > /dev/null 2>&1; pic /tmp/play.png play$fps
done
f="$(ls -t ~/Library/Logs/DiagnosticReports/T6PoC* 2>/dev/null | head -1)"
[ -n "$f" ] && echo "=== CRASH" && tail -n +2 "$f" | python3 -c '
import json,sys
d=json.load(sys.stdin); print(d["exception"]); t=d["threads"][d["faultingThread"]]
for x in t["frames"][:24]: print("  ",d["usedImages"][x["imageIndex"]].get("name"),x.get("symbol"),x.get("symbolLocation"))'
grep -q DONE "$docs/report.txt" && ! grep -q '^FAIL' "$docs/report.txt" && [ -f "$docs/play30.txt" ] && [ -f "$docs/play60.txt" ]
