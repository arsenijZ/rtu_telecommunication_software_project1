#!/bin/bash
echo "== Environment"; uname -a; docker --version; ip netns list
echo "== IP forwarding"
echo -n "host: "; sysctl -n net.ipv4.ip_forward
for ns in access core; do echo -n "$ns: "; sudo ip netns exec $ns sysctl -n net.ipv4.ip_forward; done
echo "== Ping ladder from ue"
for ip in 10.0.1.1 10.0.2.1 10.0.3.2 10.0.4.1 10.0.4.10 10.0.4.20; do
  sudo ip netns exec ue ping -c 3 $ip
done
echo "== Tracepath"; sudo ip netns exec ue tracepath -n 10.0.4.10
echo "== HTTP"; sudo ip netns exec ue curl -sI http://10.0.4.10
echo "== iperf3"; sudo ip netns exec ue iperf3 -c 10.0.4.20 -t 5
echo "== Listening sockets"
for c in app-nginx app-iperf; do
  echo "-- $c"
  sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' $c) -n ss -ltnp
done
