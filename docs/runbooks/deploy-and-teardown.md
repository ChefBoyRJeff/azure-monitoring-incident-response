# Deploy, check and tear down

[Back to the README](../../README.md)

How I deploy the monitoring foundation, check it, and remove it. Lab 4 has its own teardown steps on the [Network Watcher page](../labs/network-watcher.md#teardown-and-cost).

## Deploy
Prerequisites: an Azure subscription, the Azure CLI, Bicep, and Owner or Contributor rights. Register the providers first:

```powershell
az provider register -n Microsoft.Insights --wait
az provider register -n Microsoft.AlertsManagement --wait
```

Parameters: the alert email is private, so it lives in a gitignored file.

```powershell
Copy-Item infra\main.example.bicepparam infra\main.local.bicepparam
# edit infra\main.local.bicepparam and set alertEmail, then save
```

| File | Committed? | Purpose |
|---|---|---|
| `infra/main.example.bicepparam` | Yes | Template with a placeholder email |
| `infra/main.local.bicepparam` | No (`*.local.bicepparam` is gitignored) | Your real values |

Preview and deploy (subscription scope):

```powershell
az deployment sub what-if -l eastus -f infra\main.bicep -p infra\main.local.bicepparam
az deployment sub create  -l eastus -n monitoring-foundation -f infra\main.bicep -p infra\main.local.bicepparam
```

After every deployment:
1. Test the action group (Monitor -> Alerts -> Action groups -> `ag-lab-ops` -> Test). What-if can't verify the secure email value.
2. Check for alerts still in the *Fired* condition ([RCA-002](../rca/rca-002-cpu-metric-alert.md)).

The alerts monitor `rg-hubspoke-vms` (`monitoredResourceGroupName`), and the CPU alert watches `vm-spoke-lab2` (`cpuAlertVmName`), which must exist first. A new diagnostic setting can take a while before data appears; confirm `AzureActivity` has rows before relying on it.

Status check (read-only, $0):

```powershell
.\scripts\Test-LabStatus.ps1 -OutFile status.txt
```

It reports VM power state, NSG rules, alert rules, fired alerts, and runs the workbook's KQL queries.

## Tear down
To stop the only ongoing charge but keep the lab: delete the metric alert.

```powershell
az monitor metrics alert delete -g rg-monitoring-lab -n alert-vm-spoke-cpu-high
```

It's in the Bicep, so the next deployment recreates it.

Full teardown:
1. Close any open alerts (Monitor -> Alerts -> select -> Change state -> Closed).
2. Delete `rg-monitoring-lab` (workspace, action group, alert rules, workbook).
3. Delete the subscription diagnostic setting `diag-activitylog-to-law`. It lives outside the resource group, so deleting the RG doesn't remove it:

   ```powershell
   az monitor diagnostic-settings subscription delete -n diag-activitylog-to-law --yes
   ```
4. Optionally unregister `Microsoft.Insights` and `Microsoft.AlertsManagement` (only possible if no resources of those types remain).

The monitored Lab 2 environment isn't affected by this teardown. (Lab 2 itself was torn down separately on 11-01-2026; see the update at the top.)

Lab 4 teardown note: deleting the flow log doesn't remove the `NWTA-...` data collection rule and endpoint that Traffic Analytics created in `rg-monitoring-lab`. Delete them separately (`az resource delete --ids ...`), after the flow log.

Lesson from 11-01-2026: delete or retarget alert rules before deleting the resources they watch. Once the target is gone, `az monitor ... alert update --enabled false` fails (`ResourceGroupNotFound` for the metric alert, `ScopeIsInvalid` for the Activity log alerts), because an update sends the whole rule back for validation. Deleting still works.
