#!/bin/bash
set -e
./cleanup.sh 2>/dev/null || true
for n in ue access core; do ip netns add $n; ip netns exec $n ip link set lo up; done
ip link add ue-acc type veth peer name acc-ue
ip link add acc-core type veth peer name core-acc
ip link add core-host type veth peer name host-core
ip link set ue-acc netns ue;       ip link set acc-ue netns access
ip link set acc-core netns access; ip link set core-acc netns core
ip link set core-host netns core
ip netns exec ue     ip addr add 10.0.1.10/24 dev ue-acc
ip netns exec access ip addr add 10.0.1.1/24 dev acc-ue
ip netns exec access ip addr add 10.0.2.2/24 dev acc-core
ip netns exec core   ip addr add 10.0.2.1/24 dev core-acc
ip netns exec core   ip addr add 10.0.3.1/24 dev core-host
ip addr add 10.0.3.2/24 dev host-core
ip netns exec ue     ip link set ue-acc up
ip netns exec access ip link set acc-ue up;  ip netns exec access ip link set acc-core up
ip netns exec core   ip link set core-acc up; ip netns exec core ip link set core-host up
ip link set host-core up
ip netns exec ue     ip route add default via 10.0.1.1
ip netns exec access ip route add default via 10.0.2.1
ip netns exec core   ip route add 10.0.1.0/24 via 10.0.2.2
ip netns exec core   ip route add default via 10.0.3.2
ip route add 10.0.1.0/24 via 10.0.3.1
ip route add 10.0.2.0/24 via 10.0.3.1
sysctl -qw net.ipv4.ip_forward=1
ip netns exec access sysctl -qw net.ipv4.ip_forward=1
ip netns exec core   sysctl -qw net.ipv4.ip_forward=1
docker network create --subnet 10.0.4.0/24 --gateway 10.0.4.1 -o com.docker.network.bridge.gateway_mode_ipv4=routed dn-net
docker run -d --name app-nginx --network dn-net --ip 10.0.4.10 nginx
docker run -d --name app-iperf --network dn-net --ip 10.0.4.20 networkstatic/iperf3 -s
iptables -I DOCKER-USER -j ACCEPT
echo DEPLOYED
