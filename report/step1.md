# Project 1 – Step 1: Network deployment (Scenario A)

## Environment

The Scenario A network was deployed on a single Ubuntu Linux virtual machine (hostname  netlab ), accessed through VS Code Remote-SSH. The telecommunications path is built from Linux network namespaces and virtual Ethernet (veth) pairs, extended with a Docker user-defined bridge network that hosts the application and measurement services (hybrid Linux + Docker architecture).

| Element                | Implementation                                                          |
| ---------------------- | ----------------------------------------------------------------------- |
| Host OS                | Ubuntu Linux VM, single host                                            |
| UE / Client            | Linux network namespace ue                                              |
| Access Network         | Linux network namespace access (IP forwarding enabled)                  |
| Core Network / Gateway | Linux network namespace core (IP forwarding enabled)                    |
| Data Network           | Docker user-defined bridge dn-net , 10.0.4.0/24, routed mode (no NAT)   |
| Application Server     | Docker container app-nginx (official nginx image)                       |
| Measurement endpoint   | Docker container app-iperf ( networkstatic/iperf3 )                     |
| Integration boundary   | Linux host (root namespace), interface host-core                        |
| Interconnection        | Three veth pairs: ue-acc↔acc-ue, acc-core↔core-acc, core-host↔host-core |

Tools used for verification and observation:  iproute2  ( ip ,  ss ),  ping ,  tracepath ,  curl ,  iperf3 ,  tcpdump ,  tshark .
The environment is created by  deploy.sh , which builds the namespaces, veth pairs, addresses, routes and the Docker network and containers, and is removed by  cleanup.sh . Both scripts are stored in the project repository, which makes the deployment reproducible.

### Environment evidence:


`uname -a`
- Linux netlab 6.8.0-147-generic #147-Ubuntu SMP PREEMPT_DYNAMIC Thu Sep 24 11:39:52 UTC 2026 aarch64 aarch64 aarch64 GNU/Linux

`docker --version`
- Docker version 29.1.3, build 29.1.3-0ubuntu3~24.04.2

`ip netns list`
- core (id: 2)
- access (id: 1)
- ue (id: 0)


## Topology

![Topology](shema_topology.png)

## Components and addressing

| Node                        | Interface            | IP address                | Peer          |
| --------------------------- | -------------------- | ------------------------- | ------------- |
| ue (netns)                  | ue-acc               | 10.0.1.10/24              | access        |
| access (netns)              | acc-ue / acc-core    | 10.0.1.1/24 / 10.0.2.2/24 | ue / core     |
| core (netns)                | core-acc / core-host | 10.0.2.1/24 / 10.0.3.1/24 | access / host |
| Host (integration boundary) | host-core            | 10.0.3.2/24               | core          |
| Docker bridge dn-net        | br-c740344ab265      | 10.0.4.1/24               | containers    |
| app-nginx                   | eth0                 | 10.0.4.10/24, TCP/80      | bridge        |
| app-iperf                   | eth0                 | 10.0.4.20/24, TCP/5201    | bridge        |

### Interface evidence

```text
== ue
lo               UNKNOWN        127.0.0.1/8 ::1/128 
ue-acc@if20      UP             10.0.1.10/24 fe80::4814:acff:fed2:7425/64 
== access
lo               UNKNOWN        127.0.0.1/8 ::1/128 
acc-ue@if21      UP             10.0.1.1/24 fe80::9c3b:10ff:fe99:cba7/64 
acc-core@if22    UP             10.0.2.2/24 fe80::d81f:9fff:fe48:2f99/64 
== core
lo               UNKNOWN        127.0.0.1/8 ::1/128 
core-acc@if23    UP             10.0.2.1/24 fe80::bcbd:3eff:fe1a:680b/64 
core-host@if24   UP             10.0.3.1/24 fe80::e0a6:79ff:fe74:e318/64 
== host
host-core@if25   UP             10.0.3.2/24 fe80::3425:fbff:fe0b:79dd/64 
br-c740344ab265  UP             10.0.4.1/24 fe80::bcdb:1aff:fe39:d1b0/64 
```

## Routing

| Node   | Route                                          | Purpose                      |
| ------ | ---------------------------------------------- | ---------------------------- |
| ue     | default via 10.0.1.1                           | all traffic to access        |
| access | default via 10.0.2.1                           | upstream to core             |
| core   | 10.0.1.0/24 via 10.0.2.2; default via 10.0.3.2 | return to UE; uplink to host |
| host   | 10.0.1.0/24 and 10.0.2.0/24 via 10.0.3.1       | return path to namespaces    |
| host   | 10.0.4.0/24 dev br-c740344ab265                | Docker data network          |

IP forwarding is enabled on the host, access and core. The Docker network uses  gateway_mode_ipv4=routed , so the data network is reachable without NAT.

```text
== ue
default via 10.0.1.1 dev ue-acc 
10.0.1.0/24 dev ue-acc proto kernel scope link src 10.0.1.10 
== access
default via 10.0.2.1 dev acc-core 
10.0.1.0/24 dev acc-ue proto kernel scope link src 10.0.1.1 
10.0.2.0/24 dev acc-core proto kernel scope link src 10.0.2.2 
== core
default via 10.0.3.2 dev core-host 
10.0.1.0/24 via 10.0.2.2 dev core-acc 
10.0.2.0/24 dev core-acc proto kernel scope link src 10.0.2.1 
10.0.3.0/24 dev core-host proto kernel scope link src 10.0.3.1 
== host
10.0.1.0/24 via 10.0.3.1 dev host-core 
10.0.2.0/24 via 10.0.3.1 dev host-core 
10.0.3.0/24 dev host-core proto kernel scope link src 10.0.3.2 
10.0.4.0/24 dev br-c740344ab265 proto kernel scope link src 10.0.4.1 
```

```text
host: 1
access: 1
core: 1
```
## Services and ports

The application and measurement services run as Docker containers in the data network `dn-net`.

| Service | Container | Address:Port | Protocol | Role |
| --- | --- | --- | --- | --- |
| Nginx web server | `app-nginx` | `10.0.4.10:80` | TCP / HTTP | Application server |
| iperf3 server | `app-iperf` | `10.0.4.20:5201` | TCP and UDP | Performance measurement endpoint |

Because each container runs in its own network namespace, `ss` on the host does not show these ports. The listening sockets were therefore inspected inside the container namespaces with `nsenter`:

```bash
for c in app-nginx app-iperf; do
  echo "== $c"
  sudo nsenter -t $(docker inspect -f '{{.State.Pid}}' $c) -n ss -ltnp
done
```

*Table 1. Listening sockets inside the containers*

| Container | Local address:port | Process | Meaning |
| --- | --- | --- | --- |
| `app-nginx` | `0.0.0.0:80` | nginx (master + 6 workers) | HTTP over IPv4 |
| `app-nginx` | `[::]:80` | nginx (master + 6 workers) | HTTP over IPv6 |
| `app-nginx` | `127.0.0.11:46405` | dockerd | Docker embedded DNS (not a tested service) |
| `app-iperf` | `*:5201` | iperf3 | iperf3 server (TCP/UDP tests) |
| `app-iperf` | `127.0.0.11:34631` | dockerd | Docker embedded DNS (not a tested service) |

Raw output:

```text
== app-nginx
State   Recv-Q  Send-Q  Local Address:Port  Peer Address:Port  Process
LISTEN  0       4096    127.0.0.11:46405    0.0.0.0:*          users:(("dockerd",pid=996,fd=31))
LISTEN  0       511     0.0.0.0:80          0.0.0.0:*          users:(("nginx",pid=5741,fd=6),...,("nginx",pid=5677,fd=6))
LISTEN  0       511     [::]:80             [::]:*             users:(("nginx",pid=5741,fd=7),...,("nginx",pid=5677,fd=7))
== app-iperf
State   Recv-Q  Send-Q  Local Address:Port  Peer Address:Port  Process
LISTEN  0       4096    127.0.0.11:34631    0.0.0.0:*          users:(("dockerd",pid=996,fd=40))
LISTEN  0       4096    *:5201              *:*                users:(("iperf3",pid=5773,fd=3))
```

Nginx accepts connections on TCP/80 and iperf3 on TCP/5201. The sockets on `127.0.0.11` belong to Docker's embedded DNS resolver and are not part of the tested services.

Both services are also reachable across the full path from the UE namespace: `curl -I http://10.0.4.10` returned `HTTP/1.1 200 OK`, and `iperf3 -c 10.0.4.20 -t 5` connected to TCP/5201 and averaged about 63.9 Gbit/s (sender and receiver).


## Docker configuration

```json
{
  "Name": "dn-net",
  "Driver": "bridge",
  "IPAM": {
    "Config": [
      { "Subnet": "10.0.4.0/24", "Gateway": "10.0.4.1" }
    ]
  },
  "Options": {
    "com.docker.network.bridge.gateway_mode_ipv4": "routed"
  },
  "Containers": {
    "app-nginx":  { "IPv4Address": "10.0.4.10/24" },
    "app-iperf":  { "IPv4Address": "10.0.4.20/24" }
  }
}
```

### Container state:

```text
CONTAINER ID   IMAGE                  COMMAND                  CREATED             STATUS             PORTS      NAMES
1877ce03dfa9   networkstatic/iperf3   "iperf3 -s"              About an hour ago   Up About an hour   5201/tcp   app-iperf
16d7e543c046   nginx                  "/docker-entrypoint.…"   About an hour ago   Up About an hour   80/tcp     app-nginx
```

## Evidence of end-to-end operation

- A ping ladder from  ue  succeeds with 0% loss at every hop: 10.0.1.1 (TTL 64), 10.0.2.1 (TTL 63), 10.0.3.2 and 10.0.4.1 (TTL 62), 10.0.4.10 and 10.0.4.20 (TTL 61). TTL drops by one per routed hop, which confirms that packets traverse each node.
- `tracepath -n 10.0.4.10`  shows 4 hops: 10.0.1.1 → 10.0.2.1 → 10.0.3.2 → 10.0.4.10.
- `curl -I http://10.0.4.10`  returns  HTTP/1.1 200 OK  from nginx. This proves that the application endpoint answers over a TCP connection.
![Verification](connection_issue.png)
- `iperf3 -c 10.0.4.20 -t 5`  reaches the second container, with about 63.9 Gbit/s over TCP/5201.
- Ping RTT stays at 0.04–0.42 ms, which is expected for a virtual path in a single VM.
- The iperf3 run reported 3804 TCP retransmissions in 5 s; this is a virtual-path artefact and will be analysed in the measurement step.

```text
== ping 10.0.1.1
PING 10.0.1.1 (10.0.1.1) 56(84) bytes of data.
64 bytes from 10.0.1.1: icmp_seq=1 ttl=64 time=0.105 ms
64 bytes from 10.0.1.1: icmp_seq=2 ttl=64 time=0.118 ms
64 bytes from 10.0.1.1: icmp_seq=3 ttl=64 time=0.075 ms

--- 10.0.1.1 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2122ms
rtt min/avg/max/mdev = 0.075/0.099/0.118/0.018 ms
== ping 10.0.2.1
PING 10.0.2.1 (10.0.2.1) 56(84) bytes of data.
64 bytes from 10.0.2.1: icmp_seq=1 ttl=63 time=0.107 ms
64 bytes from 10.0.2.1: icmp_seq=2 ttl=63 time=0.166 ms
64 bytes from 10.0.2.1: icmp_seq=3 ttl=63 time=0.185 ms

--- 10.0.2.1 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2052ms
rtt min/avg/max/mdev = 0.107/0.152/0.185/0.033 ms
== ping 10.0.3.2
PING 10.0.3.2 (10.0.3.2) 56(84) bytes of data.
64 bytes from 10.0.3.2: icmp_seq=1 ttl=62 time=0.392 ms
64 bytes from 10.0.3.2: icmp_seq=2 ttl=62 time=0.196 ms
64 bytes from 10.0.3.2: icmp_seq=3 ttl=62 time=0.236 ms

--- 10.0.3.2 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2136ms
rtt min/avg/max/mdev = 0.196/0.274/0.392/0.084 ms
== ping 10.0.4.1
PING 10.0.4.1 (10.0.4.1) 56(84) bytes of data.
64 bytes from 10.0.4.1: icmp_seq=1 ttl=62 time=0.199 ms
64 bytes from 10.0.4.1: icmp_seq=2 ttl=62 time=0.346 ms
64 bytes from 10.0.4.1: icmp_seq=3 ttl=62 time=0.204 ms

--- 10.0.4.1 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2169ms
rtt min/avg/max/mdev = 0.199/0.249/0.346/0.068 ms
== ping 10.0.4.10
PING 10.0.4.10 (10.0.4.10) 56(84) bytes of data.
64 bytes from 10.0.4.10: icmp_seq=1 ttl=61 time=0.402 ms
64 bytes from 10.0.4.10: icmp_seq=2 ttl=61 time=0.447 ms
64 bytes from 10.0.4.10: icmp_seq=3 ttl=61 time=0.400 ms

--- 10.0.4.10 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2163ms
rtt min/avg/max/mdev = 0.400/0.416/0.447/0.021 ms
== ping 10.0.4.20
PING 10.0.4.20 (10.0.4.20) 56(84) bytes of data.
64 bytes from 10.0.4.20: icmp_seq=1 ttl=61 time=0.268 ms
64 bytes from 10.0.4.20: icmp_seq=2 ttl=61 time=0.073 ms
64 bytes from 10.0.4.20: icmp_seq=3 ttl=61 time=0.233 ms

--- 10.0.4.20 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2129ms
rtt min/avg/max/mdev = 0.073/0.191/0.268/0.084 ms
```
```text
 1?: [LOCALHOST]                      pmtu 1500
 1:  10.0.1.1                                              0.200ms 
 1:  10.0.1.1                                              0.012ms 
 2:  10.0.2.1                                              0.032ms 
 3:  10.0.3.2                                              0.168ms 
 4:  10.0.4.10                                             0.155ms reached
     Resume: pmtu 1500 hops 4 back 4 
```
```text
HTTP/1.1 200 OK
Server: nginx/1.31.10
Date: Sat, 05 Dec 2026 18:33:43 GMT
Content-Type: text/html
Content-Length: 896
Last-Modified: Thu, 19 Nov 2026 16:56:13 GMT
Connection: keep-alive
ETag: "6aff2a2d-380"
Accept-Ranges: bytes
```
```textConnecting to host 10.0.4.20, port 5201
[  5] local 10.0.1.10 port 35228 connected to 10.0.4.20 port 5201
[ ID] Interval           Transfer     Bitrate         Retr  Cwnd
[  5]   0.00-1.00   sec  7.23 GBytes  62.1 Gbits/sec    0   2.18 MBytes       
[  5]   1.00-2.01   sec  7.40 GBytes  63.0 Gbits/sec  3638   2.29 MBytes       
[  5]   2.01-3.03   sec  7.46 GBytes  62.6 Gbits/sec  4305   1.61 MBytes       
[  5]   3.03-4.00   sec  7.24 GBytes  64.3 Gbits/sec  2448    814 KBytes       
[  5]   4.00-5.07   sec  7.89 GBytes  63.5 Gbits/sec  298    814 KBytes       
- - - - - - - - - - - - - - - - - - - - - - - - -
[ ID] Interval           Transfer     Bitrate         Retr
[  5]   0.00-5.07   sec  37.4 GBytes  63.3 Gbits/sec  10689             sender
[  5]   0.00-5.07   sec  37.4 GBytes  63.3 Gbits/sec                  receiver

iperf Done.
```
## Packet path

The request from ue (10.0.1.10) goes to access (10.0.1.1) by the default route, then to core (10.0.2.1), then to the host (10.0.3.2). The host forwards it to the Docker bridge (10.0.4.1), and the bridge delivers it to nginx (10.0.4.10:80). The response returns in reverse through the host routes (10.0.1.0/24 via 10.0.3.1) and the core route (10.0.1.0/24 via 10.0.2.2). A successful ping alone would only prove ICMP reachability, so the evidence combines routes, TTL behaviour, a service listening on a port, a TCP connection and an HTTP 200.

## Diagnosed issue

Initially  ue  could ping the bridge gateway 10.0.4.1 but not 10.0.4.10, and the  FORWARD  and  DOCKER-USER  counters stayed at 0. This showed that packets were dropped before forwarding. Newer Docker versions block direct routed access to container IPs by default. Creating the network with  gateway_mode_ipv4=routed  fixed it.

```bash
sudo iptables -L FORWARD -v -n | head
sudo iptables -L DOCKER-USER -v -n
```

#### Counters after the fix
```text
30:docker network create --subnet 10.0.4.0/24 --gateway 10.0.4.1 -o com.docker.network.bridge.gateway_mode_ipv4=routed dn-net
```

## Conclusion

All interfaces, routes, services and application endpoints of Scenario A were configured and verified. Traffic from the UE namespace traverses access, core, the host and the Docker bridge to reach nginx (TCP/80) and iperf3 (TCP/5201), and the responses return along the same path. The iperf3 baseline (about 63.9 Gbit/s) is a virtual, single-VM value and is not representative of a real access network. The environment is ready for packet-level observation and measurements in Step 2.

### Reproducibility

```bash
./deploy.sh    # build namespaces, veth pairs, routes, Docker network and containers
./cleanup.sh   # remove everything
```

