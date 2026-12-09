# Results: milestones M1 to M5

[Back to the README](../README.md)

Everything on this page ran on 10-25-2026 against the hub-and-spoke Lab 2 VMs (`rg-hubspoke-vms`), which were torn down on 11-01-2026. Evidence file names (for example `m2-03`) are in [`evidence/`](evidence/).

## How it was built: portal first, then code
The AZ-104 exam expects portal fluency as well as CLI and Bicep, so each resource type was built in the portal first, then codified:

1. Build it in the Azure portal and capture screenshots of the successful result.
2. Export what Azure actually stored (`az ... show -o json`, kept in the gitignored `infra/export/`). The portal adds defaults and renames things. For example, it stored the email receiver as `email-ops_-EmailAction-`.
3. Write Bicep that matches the stored state.
4. Run what-if against the portal build. The goal is NoChange, apart from known what-if blind spots.
5. From then on, change everything through code, and investigate in the portal.

| Milestone | What-if vs. portal build | Evidence |
|---|---|---|
| M1 | RG, workspace, diagnostic setting: NoChange (plus an intended removal of two test tags) | `m1-07` |
| M2 | Both VM alert rules: NoChange first time | `m2-04` |
| M3/M4 | NSG alert: NoChange. Metric alert: a false change from `reference()`, fixed in code, then NoChange | `m3m4-01`, `m3m4-02` |
| M5 | Workbook: only `serializedData` reported, a known blind spot (see case 12) | `m5-03` |

The action group always shows `emailAddress -> [parameters('alertEmail')]`. That's expected, because what-if can't evaluate `@secure()` values (case 4).

## M1: Activity log in Log Analytics

| Measure | Result |
|---|---|
| `_IsBillable` | False for every row (294 rows by end of M5, `m5-01`). `AzureActivity` ingestion is free |
| Latency once data was flowing | Average 4.6 min, maximum 8 min |

![KQL ingestion latency](screenshots/m1-06-kql-ingestion-latency.png)

## M2: VM power alerts

Start `vm-spoke-lab2`, then deallocate it immediately (`m2-02`). Both alerts fired, and emails arrived at fire time. Both were then closed through the alert lifecycle with a comment.

![Fired alerts](screenshots/m2-02-fired-alerts.png)

## How long Activity log alerts took (all tests)

Event time from the Activity log vs. fire time from the Alerts Management API (`m2-03`, `m5-01`):

| Alert | Target | Event (UTC) | Fired (UTC) | Detection |
|---|---|---|---|---|
| `alert-vm-started` | vm-spoke-lab2 | 18:41:33 | 18:49:29 | 7.9 min |
| `alert-vm-deallocated` | vm-spoke-lab2 | 18:42:15 | 18:49:29 | 7.2 min |
| `alert-vm-started` | vm-hub-lab2 | 22:25:28 | 22:29:28 | 4.0 min |
| `alert-vm-started` | vm-spoke-lab2 | 22:26:38 | 22:29:28 | 2.8 min |
| `alert-nsg-rule-deleted` | nsg-spoke-lab2 | 22:38:37 | 22:39:28 | 0.8 min |
| `alert-nsg-rule-deleted` | nsg-hub-lab2 | 22:38:36 | 22:44:29 | 5.9 min |
| `alert-vm-started` | vm-hub-lab2 | 22:48:27 | 22:54:28 | 6.0 min |
| `alert-vm-started` | vm-spoke-lab2 | 22:48:40 | 22:54:28 | 5.8 min |
| `alert-vm-deallocated` | vm-hub-lab2 | 22:50:59 | 22:54:28 | 3.5 min |
| `alert-vm-deallocated` | vm-spoke-lab2 | 22:51:38 | 22:59:28 | 7.8 min |

Range 0.8–7.9 minutes. Every alert fired at x4:28 or x9:28 past the hour, so they appear to be evaluated in 5-minute batches. Detection time depends mostly on where the event lands in that cycle. That's an observation from 10 data points, not documented behavior. Design implication: Activity log alerts answer "tell me this happened, within minutes". They aren't a near-real-time control.

## M3 incident: SSH from the hub to the spoke stopped working

Full report: [RCA-001](rca/rca-001-nsg-rule-deleted-ssh-outage.md).

| Step | What happened | Evidence |
|---|---|---|
| Break | `Allow-SSH-From-Hub-Shared` (priority 100) deleted from `nsg-spoke-lab2` in the portal at 22:23:38 | `m3-02` |
| Symptom | Hub -> spoke TCP 22 timed out (dropped, not refused) | `m3-03` |
| Detection | `alert-nsg-rule-deleted` didn't fire | `m3-04` |
| Root cause | The rule matched `securityRules/delete`. A portal deletion is logged as `networkSecurityGroups/write` | `m3-04` |
| Who / how | KQL `CorrelationId` join: the write had no matching deployment, so it was a manual change | `m5-01` query A |
| Remediation | Lab 2 Bicep redeployed (drift correction); alert changed to `anyOf` both operations | `m3-05`…`m3-08` |
| Verification | TCP 22 succeeded; the corrected alert fired on the remediation write (0.8 min); Lab 2 matrix passed with IP flow verify | `m3-06`, `m3-09`, `m5-01` |

Time from break to restore: 15.6 minutes. Nothing would have alerted without the fix.

![KQL: manual vs. code NSG changes](screenshots/m3-04-kql-manual-vs-code.png)

## M4: metric alert for high CPU

Full report: [RCA-002](rca/rca-002-cpu-metric-alert.md).

| Measure | Result |
|---|---|
| Load | `scripts/cpu-load.sh` through Run Command: busy loop, self-limited to 720 s |
| Load start -> Fired | 22:27:03 -> 22:34:20 = 7.3 min |
| Load end -> Resolved | about 22:39 -> 22:47 = about 8 min (email received) |
| Unexpected | The first instance was never resolved. A second instance opened at 22:40:22 and resolved. Hypothesis: redeploying the unchanged rule at 22:38 (for the M3 fix) reset its state. Not confirmed |

## M5: workbook

One page for the incidents above:

| Section | Data source | Shows |
|---|---|---|
| Alert history | Azure Resource Graph (`alertsmanagementresources`) | Every fired alert: rule, target, Fired/Resolved, lifecycle state |
| VM power events | KQL on `AzureActivity` | When each VM started or was deallocated (compute billing on/off) |
| NSG changes: manual vs. code | KQL on `AzureActivity`, `CorrelationId` join | The M3 incident (manual) and its remediation (code) |
| VM Percentage CPU | Platform metrics | The M4 load |

![Workbook](screenshots/m5-02-workbook.png)

Codifying it: a workbook's content is a JSON string (`serializedData`) that contains the subscription ID. It's stored in [`infra/workbooks/lab-operations.workbook`](../infra/workbooks/lab-operations.workbook) with a `{subscriptionId}` token, and the template fills it in at deploy time:

```bicep
serializedData: replace(loadTextContent('../workbooks/lab-operations.workbook'), '{subscriptionId}', subscription().subscriptionId)
```
