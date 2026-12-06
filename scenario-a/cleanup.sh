#!/bin/bash
for n in ue access core; do ip netns del $n 2>/dev/null; done
ip link del host-core 2>/dev/null
docker rm -f app-nginx app-iperf 2>/dev/null
docker network rm dn-net 2>/dev/null
echo CLEANED
