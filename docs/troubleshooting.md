# Troubleshooting cases

[Back to the README](../README.md)

Every problem I hit while building this project, with what caused it and how I fixed it. The bigger incidents have their own reports in [`rca/`](rca/) and on the [Network Watcher page](labs/network-watcher.md).

| # | Symptom | Root cause | Resolution | Evidence |
|---|---|---|---|---|
| 1 | Creating the action group failed: *"The subscription is not registered to use namespace 'microsoft.insights'"* | The `Microsoft.Insights` resource provider wasn't registered. `Microsoft.AlertsManagement` was also missing | Registered both (approved, subscription-wide, no cost) | `m1-02a`, `m1-02b` |
| 2 | `AzureActivity` stayed empty after the diagnostic setting was created | Configuration was correct at every step. The new setting took about 45 minutes to start exporting, and events in that window were never delivered. No documented cause | Waited rather than recreating it; verified source vs. destination | `m1-05` |
| 3 | The portal showed *"You don't have access"* on the action group | Error 401: an expired token (authentication), not a missing role (403) | Signed in again. No role change | Session notes |
| 4 | What-if showed the action group email changing to `[parameters('alertEmail')]` | What-if doesn't evaluate `@secure()` parameters. The local parameter file still held the placeholder; deploying would have silently redirected alerts | Fixed the file; action group test after every deploy | `m1-07`, `m1-09` |
| 5 | The alert wizard listed two "Start virtual machine" signals | One maps to `Microsoft.DevTestLab` and would never fire for these VMs | Chose the `Microsoft.Compute` signal; verified the operation name | `m2-01` |
| 6 | The NSG alert rule appeared in `rg-hubspoke-vms` | The wizard's resource group field pre-fills from the selected scope | Recreated in `rg-monitoring-lab`; removed the copy | `m3-01` |
| 7 | NSG rule deleted in the portal; no alert | Portal deletion = `networkSecurityGroups/write`, not `securityRules/delete` | `anyOf` both operations; proven live | [RCA-001](rca/rca-001-nsg-rule-deleted-ssh-outage.md) |
| 8 | What-if reported a change to the metric alert's `targetResourceRegion` on every run | What-if can't evaluate `reference()` (used through `monitoredVm.location`) | Used the `location` parameter instead; what-if -> NoChange | `m3m4-01`, `m3m4-02` |
| 9 | `az rest` silently ignored query parameters (`canFetchContent`, `timeRange`) | On Windows, `az` is a batch file (`az.cmd`), and cmd.exe cuts the URL at `&` | Pass them with `--url-parameters` | `scripts/Test-LabStatus.ps1` |
| 10 | KQL `VM` and `NSG` columns came back empty | `extract()` is case-sensitive, and `_ResourceId` is lowercase | Added `(?i)` to the regex | Workbook queries |
| 11 | A PowerShell report printed `status=bool Equals(...)` | `$_.equals` resolved to the .NET `Equals()` method, not the JSON property | `PSObject.Properties['equals'].Value` | Session notes |
| 12 | What-if always showed the workbook's `serializedData` as added | A GET of a workbook omits its content unless `canFetchContent=true`, so what-if has nothing to compare | Verified by fetching the content with `--url-parameters canFetchContent=true` | `m5-03` |
| 13 | The subscription ID was found in four committed evidence files (and one in Project 4) | The pre-commit redaction only matched emails, and pushed files weren't re-checked | Sanitized; rewrote history (`git filter-branch`), force-pushed with lease, verified with `git log -S`. Leak check now scans GUIDs too | Commit history |
| 14 | Traffic Analytics tables empty 30–40 min after enabling | First-run latency: first interval aligned to the hour, landed about 43 min after enabling | Waited; confirmed with the data itself | `lab4-02` |
| 15 | Connection monitor review showed `DefaultWorkspace-...` | The portal's separate Workspace tab defaults to creating a new workspace | Unchecked the default; chose `law-monitoring-lab` | Lab 4 M3 |
| 16 | Couldn't add a deny rule at priority 90 | NSG priorities are 100–4096, and 100 was taken | Changed the scenario to an edit of an existing rule | `lab4-04` |
| 17 | Couldn't change the port on `Allow-HTTPS-From-Hub` | Service = HTTPS locks the port field | Switch Service to Custom first | RCA-003 |
| 18 | Packet capture: `PacketCaptureLocalFilePathInvalidFormat` | Hyphens in the local file name (undocumented) | Hyphen-free name; isolated on a second VM | `lab4-05` |
| 19 | Packet capture: `InternalServerError` on the spoke only | No path from the spoke VM to storage (UDR to an appliance that doesn't exist) | `Microsoft.Storage` service endpoint through Project 1 code | `lab4-05` |
| 20 | KQL syntax errors at `first` and `last` | Reserved words used as column names | Renamed to `firstSeen`, `lastSeen` | `lab4-03` |
| 21 | A truncated GUID (in an `NWTA-...` resource name) passed the leak check | The mask matched only complete GUIDs | Mask partial GUIDs and `NWTA-...` names; the leak check now looks for partial patterns | `lab4-02` |
