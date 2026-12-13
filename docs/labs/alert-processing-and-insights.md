# AZ-104 gap session: alert processing rules and the insights views

[Back to the README](../../README.md)

12-11/12-2026 · Status: completed, verified, torn down 12-12-2026 · Resource group: `rg-az104-gaps`, sending data to this project's `law-monitoring-lab` workspace and `ag-lab-ops` action group · Evidence files `gaps-*` are in [evidence](../evidence/)

## Why I did it

My AZ-104 coverage review showed three monitoring gaps:

- **Alert processing rules.** I had alert rules and an action group, but I had never suppressed or rerouted notifications.
- **VM insights.** I had queried Log Analytics, but never set up the agent and data collection rule that VM insights needs.
- **Storage and Network insights.** I had never looked at the data behind those two views.

Code: [`infra/az104-gaps/monitor.bicep`](../../infra/az104-gaps/monitor.bicep), with the existing workspace and action group passed in. I didn't take portal screenshots this time; everything below comes from the CLI and REST output in the evidence files.

## Alert processing rule: a maintenance window

Two identical Activity log alert rules fire on a VM restart in the resource group, and both use `ag-lab-ops`. The alert processing rule `apr-gaps-maintenance` matches only one of them by name, with a one-time schedule (10:23 AM to 2:33 PM Eastern) and the action **Remove all action groups**. The second rule is the control.

Microsoft Learn says a new rule can take up to 30 minutes to take effect, so I waited 70 minutes before testing.

| Check | Result | Evidence |
|---|---|---|
| Restart `vm-ops` | 11:44:53 AM | `gaps-01` |
| Fired alerts | Both rules fired at 11:52:58 AM, 8 minutes after the restart | `gaps-01` |
| Suppression | `alert-gaps-vm-restart`: `isSuppressed = True`. Control: `False` | `gaps-01` |
| Email | **Exactly one**, at 11:53 AM: "Azure Monitor alert alert-gaps-vm-restart-control was activated" | inbox |

The point I wanted to see: suppression doesn't stop the alert. Both alerts exist and show up in the alert list; only the notification is removed. During maintenance you still have the record of what happened.

The second alert processing rule, `apr-gaps-backup-to-email`, does the opposite: it **adds** the action group to Azure Backup's built-in alerts. Those alerts have no alert rule to attach an action group to. Its test is in the backup lab repo.

## VM insights

| Piece | Detail |
|---|---|
| Agent | Azure Monitor Agent (Linux) on `vm-ops`, version 1.46, auto-upgrade on, signing in with the VM's managed identity |
| Data collection rule | `dcr-vminsights-gaps`: counter `\VmInsights\DetailedMetrics` every 60 s, stream `Microsoft-InsightsMetrics`, to `law-monitoring-lab`; associated with `vm-ops` |
| Outbound | `vm-ops` had a public IP for outbound only (its NSG allows nothing inbound), so the agent could reach Azure Monitor |

| Query (12-11, about 2.5 hours of data) | Result | Evidence |
|---|---|---|
| `InsightsMetrics` rows by namespace, last 3 h | LogicalDisk 5,442 · Network 276 · Memory 142 · Computer 142 · Processor 140 | `gaps-02` |
| Time range | 3:36:30 PM to 5:58:30 PM UTC | `gaps-02` |
| CPU, last hour | average 1.7%, max 5.9%, 58 samples | `gaps-02` |
| Heartbeat | 144 beats, category "Azure Monitor Agent", version 1.46.0 | `gaps-02` |

LogicalDisk is most of the volume: it writes several counters per disk per minute. With this workspace's 0.1 GB daily cap, one VM is fine, but I'd check ingestion before adding more.

My first try sent one large KQL query and got `BadArgumentError`. I didn't find which property it objected to. Splitting it into four small queries worked.

## Storage insights

Storage insights charts the account's platform metrics, so I read the same metrics with `az monitor metrics list` (6-hour grains over the last day) for the gap session's storage account:

| Metric | Value | Evidence |
|---|---|---|
| Transactions | 39 in the first 6 hours, then 0 | `gaps-03` |
| Availability | 100% | `gaps-03` |
| SuccessE2ELatency | 22.15 ms average | `gaps-03` |
| UsedCapacity | about 10 KB average in the first 6 hours, then 29,534 bytes (the 26,725-byte App Service backup is most of that, by my reading) | `gaps-03` |

The first read, at 11:46 AM on 12-11, returned only `Transactions = 0` and nothing for the others. A day later the same metrics were all there. My guess is that I asked too soon after the account was created.

## Network insights: topology

Network Watcher's topology for `rg-az104-gaps` listed 16 resources and how they connect, and `rg-az104-gaps-moved` showed the moved VM and NIC still associated with `snet-app` in the other group (`gaps-03`). Two things it made easy to see:

- `nsg-gaps-app` is associated with the subnet, but `nsg-gaps-ops` is associated with `vm-ops`'s NIC and not with `snet-ops`. Both are valid; the topology shows which one you're dealing with.
- `nsg-arm-gaps` (from the ARM JSON test in the CI/CD repo) contains rules but is associated with nothing, so it protects nothing. That's an easy thing to miss in a list of NSGs.

## Teardown

The alert rules, both alert processing rules and the data collection rule were deleted with the rest of `rg-az104-gaps` on 12-12-2026. Removing the DCR stopped the VM insights data; the rows already ingested stay in `law-monitoring-lab` until its 30-day retention ends.

## Limitations

- One maintenance window, one VM, Activity log alerts only. I didn't test a recurring schedule or a metric alert under an alert processing rule.
- VM insights was set up by hand in Bicep, not through the portal's onboarding, and I didn't use the dependency map (it needs the Dependency agent).
- Storage and Network insights were read as the underlying data, not looked at in the portal.
