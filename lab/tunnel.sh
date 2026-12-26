#!/bin/bash
# tunnel.sh [cloudflared flags] : one quick tunnel from the namespace to 127.0.0.1:21000. Prints its address. Exit 9 on a rate limit.
echo 'no-autoupdate: true' >cf.yml
sudo ip netns exec srv sudo -u "$USER" ./cloudflared tunnel --config cf.yml --no-autoupdate --metrics 10.99.0.2:21900 "$@" --url http://localhost:21000 >cf.log 2>&1 &
for i in $(seq 45); do
	sleep 1
	grep -q 'status 429\|Too Many Requests' cf.log && { echo "rate limited" >&2; exit 9; }
	grep -q 'failed to request quick Tunnel\|provisioning failed' cf.log && { cat cf.log >&2; exit 8; }
	u=$(sed -n 's|.*\(https://[a-z0-9-]*\.trycloudflare\.com\).*|\1|p' cf.log | grep -v '//api\.' | head -1)
	if [ -n "$u" ] && grep -q 'Registered tunnel connection' cf.log; then echo "$u"; exit 0; fi
done
cat cf.log >&2
exit 7
