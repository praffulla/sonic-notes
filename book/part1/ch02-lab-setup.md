# Chapter 2 — Setting Up the Lab: sonic-vs

> Part I — Installation, System Topology & Build · [Back to index](../../README.md)

> [!NOTE]
> **In this chapter**
>
> - **2.1** Why sonic-vs is the right lab environment for learning SONiC internals
> - **2.2** What you need before you start
> - **2.3** Loading the SONiC image
> - **2.4** Building the lab topology with veth pairs
> - **2.5** Starting SONiC and verifying the services

---

## 🧪 2.1 Why sonic-vs

Before writing any configuration or querying a Redis database, you need something to run SONiC
on. For this book, that is **sonic-vs** — SONiC's official virtual switch image.

sonic-vs runs the entire SONiC control plane — `orchagent`, `syncd`, `bgpd`, `portsyncd`,
`lldpd` and the Redis databases — in a single Docker container on any Linux host. The only
difference from production SONiC is that the data plane is a software stub
(`libsaivs.so`) rather than a real switching chip. That means packets do not
actually get forwarded, but every piece of state machinery you are here to learn works exactly as
it does on hardware:

| What works in sonic-vs | What does not |
|---|---|
| CONFIG_DB, APPL_DB, ASIC_DB, STATE_DB, COUNTERS_DB | Actual packet forwarding |
| orchagent receiving table updates and generating SAI calls | Hardware counters (counts are always zero) |
| BGP sessions, route learning, FIB programming | PFC / buffer state tied to real ASIC queues |
| LLDP neighbor discovery over veth pairs | |
| `show`, `config`, `sonic-db-cli` commands | |
| Flex counters, telemetry pipelines | |

> [!TIP]
> **The honest framing:** sonic-vs is not a network emulator — it does not pretend to forward
> packets. It is the full SONiC control plane running on a fake chip. That is exactly what this
> book is about: how state moves through the control plane from configuration to Redis to SAI.
> For that purpose sonic-vs and real hardware are identical.

---

## 🛠 2.2 What you need

- A Linux host with **Docker** installed (any recent version)
- **~1 GB** of free disk space for the image
- **~2 GB** of free RAM while the container is running
- `iproute2` for creating virtual interfaces (`ip link` command)
- `sudo` or root access

No special hardware, no hugepages, no DPDK, no PCI devices.

---

## 📦 2.3 Loading the SONiC image

The sonic-vs image is published in SONiC's public CI on every successful build from the
`master` branch.

**Step 1 — Download the image.**

```bash
wget "https://sonic-build.azurewebsites.net/api/sonic/artifacts?branchName=master&platform=vs&target=target%2Fdocker-sonic-vs.gz" \
     -O docker-sonic-vs.gz
```

This is roughly 900 MB; it takes a few minutes on a fast connection.

**Step 2 — Load it into Docker.**

```bash
docker load -i docker-sonic-vs.gz
```

Docker prints the image name and ID when done:

```
Loaded image: docker-sonic-vs:latest
```

**Step 3 — Tag it with the name the lab scripts expect.**

The start script used in the next section looks for `docker-sonic-vpp:latest`. Create an alias:

```bash
docker tag docker-sonic-vs:latest docker-sonic-vpp:latest
```

This creates no extra disk usage — both names point to the same image.

---

## 🔌 2.4 Building the lab topology

The lab connects the SONiC container to the Linux host with two **veth pairs** — virtual
Ethernet cables. Each pair has two ends: one end goes into the SONiC container (becoming an
Ethernet port), the other stays on the host (for injecting test traffic or connecting a second
SONiC instance).

```
lab-eth0 ◄──── veth pair 0 ────► lab-vs0 → Ethernet0 (inside SONiC)
lab-eth1 ◄──── veth pair 1 ────► lab-vs1 → Ethernet4 (inside SONiC)
```

![Lab topology](../../diagrams/ch02/lab-topology.svg)

Create the two pairs and bring up the host-side ends:

```bash
sudo ip link add lab-eth0 type veth peer name lab-vs0
sudo ip link add lab-eth1 type veth peer name lab-vs1
sudo ip link set lab-eth0 up
sudo ip link set lab-eth1 up
```

Verify:

```bash
ip -brief link show | grep lab
```

You should see four interfaces. The SONiC-side ends (`lab-vs0`, `lab-vs1`) are `DOWN` for now
— they come up when the container starts and takes ownership of them.

---

## 🚀 2.5 Starting SONiC and verifying the services

**Step 1 — Start the container.**

SONiC needs a small network namespace container (`k8s.gcr.io/pause`) to hold the shared network
namespace before the main container starts. The following command takes care of everything:

```bash
sudo docker run \
  --name sonic-vs-nss \
  -d --rm \
  k8s.gcr.io/pause

sudo docker run \
  --name sonic-vs \
  --init --privileged \
  --network container:sonic-vs-nss \
  -e SONIC_NUM_PORTS=2 \
  -e VPP_DPDK_PORTS=lab-vs0,lab-vs1 \
  -e DPDK_DISABLE=y \
  -e NO_LINUX_NL=y \
  -e VPP_CONF_DB= \
  -e BGPD_GRACEFUL_RESTART_ARG= \
  -d docker-sonic-vpp:latest
```

> [!NOTE]
> **What the environment variables do:**
> - `SONIC_NUM_PORTS=2` — tells SONiC how many ports to expect
> - `VPP_DPDK_PORTS=lab-vs0,lab-vs1` — the veth interfaces to wire as Ethernet ports
> - `DPDK_DISABLE=y` — no DPDK, we are using plain Linux veths
> - `NO_LINUX_NL=y` — skips a Netlink listener that conflicts in VS mode
> - `BGPD_GRACEFUL_RESTART_ARG=` — sets the variable that the FRR bgpd config references

**Step 2 — Wait about 60 seconds, then check that services are running.**

```bash
docker exec sonic-vs supervisorctl status
```

Expected output (some services may still be starting):

```
dependent-startup                EXITED    ...
lldpd                            RUNNING   pid 24, ...
orchagent                        RUNNING   pid 134, ...
portsyncd                        RUNNING   pid 128, ...
redis-server                     RUNNING   pid 59, ...
rsyslogd                         RUNNING   pid 43, ...
start.sh                         RUNNING   pid 9, ...
syncd                            RUNNING   pid 92, ...
bgpd                             RUNNING   pid ..., ...
```

The critical ones are `redis-server`, `syncd`, `orchagent` and `portsyncd`. Once these are
`RUNNING`, the lab is ready.

**Step 3 — Confirm Redis is up and CONFIG_DB is populated.**

```bash
docker exec sonic-vs redis-cli ping
```

```
PONG
```

```bash
docker exec sonic-vs sonic-db-cli CONFIG_DB keys "PORT|Ethernet*" | sort | head -5
```

```
PORT|Ethernet0
PORT|Ethernet100
PORT|Ethernet104
PORT|Ethernet108
PORT|Ethernet112
```

SONiC loaded a default port map with 32 ports. `Ethernet0` and `Ethernet4` are the ones backed
by real veth interfaces; the rest are present in CONFIG_DB but have no hardware behind them.
This is harmless — in every chapter that follows we work with `Ethernet0` and `Ethernet4`.

---

The lab is now running. In the next chapter we walk through every container in a production
SONiC deployment and see how they map to the processes running in sonic-vs.

---

## 📝 Check yourself

1. sonic-vs does not forward packets. Why is it still a valid environment for every chapter in
   this book?
2. What is the difference between `lab-eth0` and `lab-vs0`? Which one does SONiC see as a
   port?
3. Why are there 32 ports in CONFIG_DB when you only passed two veth interfaces?
4. `redis-server` starts before `orchagent`. What breaks if that order were reversed?
5. You run `docker exec sonic-vs supervisorctl status` and see `syncd STARTING`. What would
   you wait for before trusting any ASIC_DB entries?
