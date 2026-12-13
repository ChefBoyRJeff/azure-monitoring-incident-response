# Azure Monitoring and Incident Response

Monitoring for my hub-and-spoke lab with Azure Monitor: the subscription's Activity log in a Log Analytics workspace, alert rules that e-mail me, and a workbook that puts alerts, VM power events, NSG changes and CPU on one page. I built each piece in the portal first, then wrote it in Bicep and used what-if to prove the code matched. Then I broke the lab on purpose to see what the monitoring caught and what it missed. It's lab work in my own subscription, done while studying for AZ-104.

> **Status:** the workspace, action group and workbook are still deployed in `rg-monitoring-lab` at $0, and the subscription's Activity log is still flowing into the workspace (8,773 rows in the last 30 days, 0 billable, on 12-09-2026: [check](docs/evidence/check-2026-12-09.txt)). The four alert rules were deleted on 11-01-2026 when the VMs they watched were torn down. Lab 4 (Network Watcher) was torn down the day it ran.

| Piece | Name | What it does |
|---|---|---|
| Log Analytics workspace | `law-monitoring-lab` | Holds the Activity log for KQL queries. 30-day retention, 0.1 GB daily cap |
| Subscription diagnostic setting | `diag-activitylog-to-law` | Sends all 8 Activity log categories to the workspace |
| Action group | `ag-lab-ops` | E-mails me when an alert fires |
| Activity log alerts (deleted 11-01) | `alert-vm-started`, `alert-vm-deallocated`, `alert-nsg-rule-deleted` | Tell me when a VM starts or stops billing, and when an NSG changes |
| Metric alert (deleted 11-01) | `alert-vm-spoke-cpu-high` | CPU over 80% for 5 minutes; fires and resolves on its own |
| Workbook | Lab Operations | Alert history, VM power events, NSG changes (manual vs. code), CPU |

## Architecture
```mermaid
flowchart LR
  subgraph SUB["Subscription"]
    AL["Activity log<br/>(every create, update, delete, start, stop)"]
    DS["Diagnostic setting<br/>diag-activitylog-to-law"]
    subgraph LAB["rg-hubspoke-vms (the Lab 2 VMs)"]
      VMS["vm-hub-lab2, vm-spoke-lab2"]
      NSG["nsg-hub-lab2, nsg-spoke-lab2"]
    end
    subgraph MON["rg-monitoring-lab"]
      LAW["law-monitoring-lab<br/>30 days, cap 0.1 GB/day"]
      AR["Activity log alerts<br/>VM started, VM deallocated, NSG changed"]
      MA["Metric alert<br/>CPU > 80%"]
      WB["Workbook"]
      AG["ag-lab-ops (e-mail)"]
    end
    MET["Platform metrics<br/>(Percentage CPU)"]
  end
  VMS & NSG -- "control-plane events" --> AL
  VMS -- "no agent needed" --> MET
  AL --> DS --> LAW
  AL -- "evaluated directly" --> AR
  MET --> MA
  AR & MA --> AG --> EMAIL["E-mail"]
  LAW -- "KQL" --> WB
  MET --> WB
```

Two kinds of alerts, and the difference mattered in testing. Activity log alerts read the Activity log directly, not the workspace, so they kept working while the workspace was slow to start receiving data. They're stateless: one alert per event, nothing to resolve. The metric alert reads CPU metrics and is stateful: it fires, then resolves itself when CPU drops. The workspace is for investigating with KQL, not for detecting; it only takes the free `AzureActivity` table, which I confirmed in the data with `_IsBillable`, not just in the docs.

## What the monitoring caught, and what it missed
The most useful result was a miss. I deleted the NSG rule that lets the hub SSH into the spoke, in the portal, to act out a human mistake. SSH timed out as expected, but the alert I'd built for exactly this case didn't fire. Reading the Activity log showed why: the portal doesn't log a "security rule delete". It saves the whole NSG, so the operation is `networkSecurityGroups/write`, and my alert only matched `securityRules/delete`, which is what the CLI logs. A KQL query joining on `CorrelationId` showed the change didn't come from any deployment, so it was manual. I restored the rule by redeploying the network's Bicep, changed the alert to match either operation, and the remediation deployment itself fired the corrected alert 0.8 minutes later. Break to restore took 15.6 minutes. Full report: [RCA-001](docs/rca/rca-001-nsg-rule-deleted-ssh-outage.md).

The other results:
- **Activity log alerts took 0.8 to 7.9 minutes** across 10 tests, and every one fired at 4:28 or 9:28 past the hour. That looks like 5-minute batch evaluation; it's my observation from 10 data points, not something I found documented. These alerts are for "tell me it happened", not for stopping anything.
- **The CPU alert fired 7.3 minutes after the load started** and resolved about 8 minutes after it ended. The first alert instance never resolved; a second one opened after I redeployed the rule and resolved normally. My hypothesis is the redeploy reset its state. Not confirmed. [RCA-002](docs/rca/rca-002-cpu-metric-alert.md).
- **What-if has blind spots I hit for real:** it can't see `@secure()` values (I nearly deployed a placeholder e-mail address), it can't evaluate `reference()`, and a workbook's GET leaves out its content.

All the numbers, tables and screenshots: [docs/results.md](docs/results.md). Every problem I hit while building it (21 of them, from an unregistered resource provider to a subscription ID I had to scrub from Git history): [docs/troubleshooting.md](docs/troubleshooting.md).

## Network Watcher (Lab 4)
The first part only watches who changed what. Lab 4 added whether packets actually get through: a connection monitor testing TCP 443 and 22 every 30 seconds with an alert, a VNet flow log with Traffic Analytics, and packet capture, on two VMs on my hub-and-spoke network. Then I changed an allow rule's port from 443 to 8443, the kind of typo someone makes during a change. The alert fired in 2.9 minutes and the outage lasted 7.2. Every Network Watcher tool named the deny rule doing the blocking, but that rule was working as designed; only the activity log and a what-if against the code showed what had actually changed ([RCA-003](docs/rca/rca-003-nsg-port-typo-web-outage.md)).

Packet capture then failed on the spoke VM only. The same capture on the hub VM worked, and next hop from the spoke to storage said `None`: the spoke's route table sends `0.0.0.0/0` to a network appliance that doesn't exist, which also blackholes Azure Storage. I fixed it with a storage service endpoint in my [hub-and-spoke project](https://github.com/ChefBoyRJeff/azure-hub-spoke-network)'s Bicep.

Details: [docs/labs/network-watcher.md](docs/labs/network-watcher.md).

## Alert processing rules and insights (AZ-104 gap session)
Two identical alert rules fired on one VM restart; an alert processing rule with a maintenance window suppressed one, and exactly one email arrived. The suppressed alert still existed, marked `isSuppressed`. A second rule added an action group to Azure Backup's built-in alerts. I also set up VM insights with the Azure Monitor Agent and a data collection rule (6,142 InsightsMetrics rows in about 2.5 hours, most of them disk counters), and read the data behind Storage insights and the Network insights topology.

Details: [docs/labs/alert-processing-and-insights.md](docs/labs/alert-processing-and-insights.md).

## Cost
The `AzureActivity` table, Activity log alerts, platform metrics, the action group's e-mails and the workbook are free, and the workspace has a 0.1 GB daily cap as a guardrail. The only ongoing charge was the metric alert, about $0.10 a month, until I deleted it on 11-01. The test VMs ran under 30 minutes in total for the milestone tests and were deallocated after each one. Lab 4 cost about $0.25 (estimate). Today the project costs $0.

## Security
- The alert e-mail address lives in a gitignored `*.local.bicepparam` file and is a `@secure()` parameter, so it stays out of the repo and the deployment history.
- No subscription or tenant IDs in the code: scopes use `subscription().id`, and the workbook file has a `{subscriptionId}` token filled in at deploy time.
- Evidence and screenshots are checked for e-mail addresses and GUIDs before every commit. That check only looked for e-mail addresses at first, and four evidence files went out with my subscription ID. I scrubbed them, rewrote the Git history and verified it (case 13 in [troubleshooting](docs/troubleshooting.md)). GitHub still serves the old commits to anyone who has their exact hash; a subscription ID isn't a credential, but I'd rather it weren't there.

Deploy, check and teardown steps: [docs/runbooks/deploy-and-teardown.md](docs/runbooks/deploy-and-teardown.md).

## Repository layout
| Path | Contents |
|---|---|
| `infra/main.bicep` | Subscription scope: resource group, the monitoring module, the Activity log diagnostic setting |
| `infra/modules/monitoring.bicep` | Workspace, action group, Activity log alerts (one loop), metric alert, workbook |
| `infra/workbooks/` | The workbook's content, with a `{subscriptionId}` token |
| `infra/lab4/netwatch.bicep` | Lab 4: flow log, Traffic Analytics, connection monitor and its alert (what-if only) |
| `infra/az104-gaps/monitor.bicep` | AZ-104 gap session: VM insights data collection rule, two restart alerts and two alert processing rules |
| `infra/main.example.bicepparam` | Parameter template; copy it to `main.local.bicepparam` (gitignored) for your e-mail |
| `scripts/` | `Test-LabStatus.ps1` (read-only status and the workbook's KQL), the CPU load and SSH test scripts run through Run Command |
| `docs/results.md`, `docs/troubleshooting.md` | Results with screenshots; every problem and its fix |
| `docs/rca/` | Root-cause reports RCA-001 to RCA-003 |
| `docs/labs/` | Lab 4: Network Watcher; the AZ-104 gap session's alert processing rules and insights |
| `docs/runbooks/` | Deploying, checking and tearing down |
| `docs/evidence/`, `docs/screenshots/` | Unedited command output and checked screenshots |
| `docs/plan.md`, `docs/interview-guide.md` | The original plan; how I talk about this project |

## Limitations
- Activity log alerts take minutes, so they're awareness, not protection. The NSG alert also catches every NSG redeploy: one remediation produced three alerts, one of them unexplained. An alert processing rule for planned deployments would cut that down; I didn't add one.
- The alerts detect; they don't prevent. RBAC or a resource lock would stop the change in the first place.
- No alert for a VM shut down from inside the OS (stopped but still billing), and none for the workspace reaching its daily cap.
- The diagnostic setting took about 45 minutes to start sending data, and events from that window never arrived. I don't know why.
- Lab 4 had one test path, TCP only, and its connection monitor and alert are untagged because the portal created them that way.

All resources were in my own lab subscription; e-mail addresses and IDs are masked in the evidence.
