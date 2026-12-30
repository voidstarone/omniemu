#!/bin/bash
# Replaces the program in the already installed app, starts it, and prints its logs.
# Usage: deploy.sh <ssh key> <tv address> [seconds to run before reading the logs]
set -euo pipefail
cd "$(dirname "$0")"
id=com.omniemu.tvprobe
app=/media/developer/apps/usr/palm/applications/$id
tv() { ssh -i "$key" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=8 "root@$host" "$@"; }
key=$1 host=$2 seconds=${3:-15}
tv "luna-send -n 1 -w 3000 luna://com.webos.applicationManager/closeByAppId '{\"id\":\"$id\"}' >/dev/null; sleep 1
    cat > $app/tvprobe.new && chmod 755 $app/tvprobe.new && mv $app/tvprobe.new $app/tvprobe" \
  < "build/data/usr/palm/applications/$id/tvprobe"
tv "rm -f /tmp/tvprobe-*.csv
    luna-send -n 1 -w 5000 luna://com.webos.applicationManager/launch '{\"id\":\"$id\"}'
    sleep $seconds; echo \"pid \$(pidof tvprobe)\"; cat /tmp/tvprobe.log
    for f in /tmp/tvprobe-*.csv; do echo \$f; awk -F, 'NR>1 && NF==7 {n++; l=\$3-\$2; if (l>w) w=l; t+=\$4; if (\$4>m) m=\$4; q[\$7]++}
      END {if (n) print n \" frames, latest start \" w \" us late, submit average \" t/n \" us, worst \" m \" us\"; for (k in q) print \"queue \" k \": \" q[k] \" frames\"}' \$f; tail -n 3 \$f; done"
