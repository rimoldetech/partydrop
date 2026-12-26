#!/bin/bash
# rate.sh MBIT : throttle what the namespace downloads. 0 removes it.
sudo tc qdisc del dev vh root 2>/dev/null
[ "$1" = 0 ] || sudo tc qdisc add dev vh root tbf rate "$1mbit" burst 32k latency 200ms
sudo tc -s qdisc show dev vh
