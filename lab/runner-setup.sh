#!/bin/bash
# Puts the server side (origin + cloudflared) in a network namespace, so only its download can be throttled.
set -ex
sudo ip netns add srv
sudo ip link add vh type veth peer name vs
sudo ip link set vs netns srv
sudo ip addr add 10.99.0.1/24 dev vh
sudo ip link set vh up
sudo ip -n srv addr add 10.99.0.2/24 dev vs
sudo ip -n srv link set vs up
sudo ip -n srv link set lo up
sudo ip -n srv route add default via 10.99.0.1
sudo sysctl -qw net.ipv4.ip_forward=1
sudo iptables -t nat -A POSTROUTING -s 10.99.0.0/24 ! -o vh -j MASQUERADE
sudo iptables -I FORWARD -i vh -j ACCEPT
sudo iptables -I FORWARD -o vh -j ACCEPT
sudo mkdir -p /etc/netns/srv
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' | sudo tee /etc/netns/srv/resolv.conf
sudo sysctl -w net.core.rmem_max=7500000 net.core.wmem_max=7500000
