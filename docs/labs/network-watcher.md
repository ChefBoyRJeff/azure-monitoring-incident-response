# Lab 4: Network Watcher

[Back to the README](../../README.md)

11-05-2026 · Status: completed, verified, torn down the same day · Workload: two VMs in `rg-netwatch-lab` on the [Project 1 network](https://github.com/ChefBoyRJeff/azure-hub-spoke-network)

## Why I did it

The earlier milestones watch the control plane: who changed what. They can't tell you whether packets actually get through. In the Project 1 Lab 3 incident, I had to diagnose one command at a time, and Network Watcher couldn't even test the probe address. This lab adds the data-plane tools:

- a continuous synthetic test that alerts: connection monitor
- a record of every allowed and denied flow: VNet flow logs, queryable through Traffic Analytics
- packets on demand: packet capture

Then it breaks the network on purpose to see what each tool shows.

## Architecture

```mermaid
flowchart LR
  subgraph HUB["vnet-hub (Project 1)"]
    H["vm-nw-hub 10.0.1.20<br/>snet-shared (private, no NSG)<br/>Network Watcher agent"]
  end
  subgraph SPOKE["vnet-spoke1 (Project 1)"]
    S["vm-nw-spoke1 10.1.1.20<br/>HTTP on 443<br/>Network Watcher agent"]
    NSG["nsg-spoke1-workload"]
    RT["rt-spoke1-workload<br/>0.0.0.0/0 -> 10.0.1.4 (no NVA)"]
  end
  SA["stnwlab... (Standard LRS)<br/>raw flow logs, .cap files"]
  LAW["law-monitoring-lab<br/>NTANetAnalytics,<br/>NWConnectionMonitor*"]
  AL["alert cm-hub-to-spoke1<br/>TestResult max > 2"] --> AG["ag-lab-ops (email)"]
  H -->|"connection monitor TCP 443 + 22 every 30 s"| S
  NSG -.->|"VNet flow log (JSON v2)"| SA
  SA -->|"Traffic Analytics every 10 min"| LAW
  H -.->|"test results"| LAW
  LAW --- AL
  S -.->|"packet capture upload<br/>(needed a service endpoint)"| SA
```

| Resource | Built | Key settings |
|---|---|---|
| `vm-nw-hub`, `vm-nw-spoke1` | CLI (M1) | D2als_v6, Ubuntu 24.04, no public IP, Network Watcher agent 1.4. Standard security type, not Trusted Launch |
| `stnwlab...` storage account | Portal | Standard LRS, East US (it must be in the VNet's region), TLS 1.2, no anonymous access |
| `fl-vnet-spoke1` (VNet flow log) | Portal | Target vnet-spoke1, 1-day retention, Traffic Analytics every 10 min into `law-monitoring-lab` |
| `cm-hub-to-spoke1` (connection monitor) | Portal | `tc-tcp-443` and `tc-tcp-22`, every 30 s, thresholds 5% failed / 100 ms. Output to `law-monitoring-lab` |
| `cm-hub-to-spoke1` (metric alert) | Portal (auto-named) | `TestResult` Maximum > 2 (1 = Pass, 2 = Warning, 3 = Fail), 5-min window, every 1 min, auto-resolve, Sev 3, `ag-lab-ops` |

NSG flow logs can no longer be created (blocked since June 2025, retired in September 2027), so this lab uses VNet flow logs.

## Results

| Test | Result | Evidence |
|---|---|---|
| Flow log: allowed vs. denied | 20 × HTTP 443 and 10 × SSH logged as `B`/`E` under their allow rules; 10 × TCP 8080 logged as 30 `D` (denied) under `Deny-VNet-Inbound` | `lab4-02` |
| Why 30 denials from 10 attempts | A sender-side `tcpdump` showed 3 SYNs per attempt, about 1 s apart, not 1 s and 3 s. The kernel setting `tcp_syn_linear_timeouts = 4` explains it: the first SYN retries are evenly spaced | `lab4-05` |
| Connection monitor baseline | 100% pass; RTT 1.7 ms (443) and 3.8 ms (22) | `lab4-03` |
| Incident (M4) | Port typo on the allow rule. Alert fired 2.9 min after the change; email received; outage 7.2 min; alert resolved 10.7 min after the fix | [RCA-003](../rca/rca-003-nsg-port-typo-web-outage.md), `lab4-04` |
| Traffic Analytics view of the incident | 443 Denied, 637 flows, 16:20:40–16:27:44, matching the break and the fix to within seconds | `lab4-02` |
| Packet capture, receiver side | 0 packets captured on the spoke VM while its NSG dropped the SYNs, which proves NSG drops happen before the guest OS | `lab4-05` |
| Portal -> code | Connection monitor and alert NoChange on the first what-if; flow log differs only in `reference()` values | `lab4-06` |

## Investigation 1: Traffic Analytics showed no data

Symptom. `NTANetAnalytics` returned no rows at 16:11 and again at about 16:24, 30–40 minutes after enabling.

Diagnosis. The flow log was enabled and the raw blobs were being written. Traffic Analytics had created a data collection rule and endpoint in `rg-monitoring-lab`, and the workspace held 10 `NTANetAnalytics` rows by 16:45.

Root cause: first-run latency. The first processing interval was aligned to the hour (16:00–16:21) and landed at 16:25:06, about 43 minutes after enabling. My two earlier queries ran just before. After that, each 10-minute interval landed about 5 minutes after it ended.

Lesson. Confirm data exists before concluding a pipeline is broken. My first conclusion ("no longer normal lag") was wrong.

## Investigation 2: packet capture wouldn't start on the spoke VM

The activity log held the real errors; the portal showed only a generic message for the second one.

| Error | Root cause | How it was proven |
|---|---|---|
| `PacketCaptureLocalFilePathInvalidFormat` (6 attempts) | Hyphens in the local file name (`/var/captures/pc-spoke1-8080.cap`). Not documented; the docs only say the path must start with `/var/captures` and include `*.cap` | Creating the folder changed nothing. `/var/captures/pchub.cap` worked on the hub. A hyphenated name was also rejected on the hub, where everything else worked |
| `InternalServerError` (storage-only capture) | The spoke VM couldn't reach the storage account. `rt-spoke1-workload` sends `0.0.0.0/0`, which includes storage's public IPs, to `10.0.1.4`, where no appliance exists. Next hop reported `None` | Control: the identical capture on the hub VM (no route table) worked and uploaded an 834-byte `.cap`. The hub reached storage (HTTP 400), the spoke timed out |

Fix (through code, in Project 1): a `Microsoft.Storage` service endpoint on the spoke subnets (`modules/spoke.bicep`). It adds routes for the region's storage address ranges with next hop `VirtualNetworkServiceEndpoint`. Those routes are more specific than `0.0.0.0/0`, so they win. What-if showed 0 deletions; then the deploy.

Verified: next hop -> `VirtualNetworkServiceEndpoint`; storage from the spoke `000` -> HTTP 400; the spoke capture ran and uploaded its `.cap`.

Trade-off: storage traffic now bypasses any future hub firewall. A private endpoint (Project 7) is the stricter option. Azure also added `westus` and `westus3` to the endpoint's locations by itself, which I recorded as no-effect noise in what-if.

## Findings

1. Network Watcher names the rule that blocks, not the rule that changed. In RCA-003, every tool named `Deny-VNet-Inbound`. Only the activity log and the what-if against code found the edited rule.
2. A capture on the receiving VM can't see NSG-dropped traffic. Capture on the sender, or read the flow log.
3. The portal defaults to a new default workspace for connection monitor (a separate Workspace tab), which would bypass the 0.1 GB daily cap. Caught on the Review page.
4. The portal put the alert in `NetworkWatcherRG`, named it after the monitor, and locked the name field. The connection monitor and alert have no tags.
5. Traffic Analytics leaves its data collection rule and endpoint behind when the flow log is deleted. Both had to be removed by hand at teardown.
6. The activity log lags. Two of my timeline calculations were wrong because events arrived late. One portal fix also produced two rule writes 9 seconds apart, which is unexplained.

## Evidence

| File | Contents |
|---|---|
| `lab4-00-preflight.txt` | Providers, Network Watcher, workspace, the Project 1 network, free IPs, VM size and quota, policy, budgets |
| `lab4-01-build.txt` | VMs, agent, web server, baseline tests, storage account check |
| `lab4-02-flow-logs.txt` | Flow log config, raw tuples (B/E/D), the Traffic Analytics investigation |
| `lab4-03-connection-monitor.txt` | Connection monitor and alert config, first results, metrics |
| `lab4-04-incident-nsg-edit.txt` | The M4 incident: detection, investigation, fix, recovery, corrected timeline |
| `lab4-05-packet-capture.txt` | Storage path predictions, capture failures and their error codes, control tests, the fix, SYN timing |
| `lab4-06-bicep-whatif.txt` | What-if of `infra/lab4/netwatch.bicep` against the portal build |
| `lab4-07-teardown.txt` | Teardown and verification |

## Teardown and cost

Removed:
- the connection monitor and its alert, and the flow log (all in `NetworkWatcherRG`)
- the Traffic Analytics data collection rule and endpoint, by hand
- `rg-netwatch-lab` (VMs, disks, NICs, storage account)

After teardown: 0 VMs in the subscription, 0 flow logs, 0 connection monitors, 0 packet captures, 0 metric alerts. The Project 1 network still has its 7 resources; the service endpoint stays in code.

Cost estimate, not a billed figure:
- two D2als_v6 for about 1.8 hours: about $0.25
- Traffic Analytics and flow logs: a few MB, so cents (flow logs have a 5 GB/month free tier)
- connection monitor: inside the free 10 tests
- storage: under $0.01
