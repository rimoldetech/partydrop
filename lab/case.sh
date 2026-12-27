#!/bin/bash
# case.sh ID LABEL FILES SIZE_MIB NTHREAD MAXSECS CONF_LINE [HOOK] : one upload run in lab ID with a fresh copyparty.
cd "$(dirname "$0")"
id=$1 label=$2 nf=$3 sz=$4 nt=$5 max=$6 conf=$7 hook=$8
d=run$id/w; rm -rf $d; mkdir -p $d/share $d/pdd $d/src
for i in $(seq $nf); do head -c $((sz*1048576)) /dev/urandom >$d/src/f$i.bin; done
pw=$(head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n')
url=${URL:-https://10.9.$id.2}
sed -e "s|@PORT@|21000|; s|@BIND@|${BIND:-127.0.0.1}|; s|@USERNAME@|admin|; s|@PASSWORD@|$pw|; s|@SITE_LINE@|site: $url/|; s|@SHARE@|../share|; /vc-/d; /@MASK_LINES@/d; /custom.conf/d" ../copyparty.conf.in |
	awk -v c="$conf" '/@UPLOAD_LINE@/{n=split(c,a,"~");for(i=1;i<=n;i++)print "  " a[i];next}{print}' >$d/pdd/copyparty.conf
cp ../sfx.py $d/pdd/
ns=${NS-ip netns exec s$id}
( cd $d/pdd && exec $ns env PRTY_NO_CFSSL=1 XDG_CONFIG_HOME=$PWD python3 sfx.py -c copyparty.conf --no-ansi >cpp.log 2>&1 ) & cp=$!
for i in $(seq 60); do $ns bash -c 'exec 3<>/dev/tcp/127.0.0.1/21000' 2>/dev/null && break; sleep 0.5; done
nsc=${NSC-ip netns exec c$id}
j=$(python3 - "$url/" "$PWD/$d/src" "$pw" "$nt" "$max" "$label" "$hook" "$CHROME" "$PWD/run$id/raw-$label.json" <<'P'
import json,sys
a=sys.argv[1:]
print(json.dumps(dict(url=a[0],dir=a[1],user="admin",pw=a[2],nthread=int(a[3]),max=int(a[4]),label=a[5],hook=a[6] or None,chrome=a[7] or None,raw=a[8])))
P
)
env -u HTTPS_PROXY -u HTTP_PROXY -u https_proxy -u http_proxy -u ALL_PROXY timeout $((max+120)) $nsc node drive.mjs "$j" 2>&1 | tee run$id/last.out | grep -a 'RESULT\|Error' | tee -a run$id/results.txt
cpu=$(for p in $(pgrep -f 'sfx.py -c copyparty.con[f]'); do [ "$(readlink /proc/$p/cwd)" = "$PWD/$d/pdd" ] && [ "$(cat /proc/$p/comm)" != sudo ] && awk '{print ($14+$15)/100}' /proc/$p/stat; done | awk '{s+=$1}END{print s+0}')
good=0; for i in $(seq $nf); do cmp -s $d/src/f$i.bin $d/share/f$i.bin && good=$((good+1)); done
echo "CHECK $label files_ok=$good/$nf dc=$(grep -ac 'client d/c' $d/pdd/cpp.log) busy=$(grep -ac 'already being written' $d/pdd/cpp.log) got=$(grep -ac 'already got that' $d/pdd/cpp.log) cpu=${cpu}s" | tee -a run$id/results.txt
kill $cp; wait $cp 2>/dev/null; pkill -f "$PWD/$d/pdd" 2>/dev/null
cp $d/pdd/cpp.log run$id/cpp-$label.log; rm -rf $d/src $d/share
