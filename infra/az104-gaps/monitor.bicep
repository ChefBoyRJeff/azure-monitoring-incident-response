// AZ-104 gap session (12-11-2026): VM insights, alert rules and alert processing rules. Resource group: rg-az104-gaps.
// Reuses the existing workspace and action group from azure-monitoring-incident-response (rg-monitoring-lab).
targetScope = 'resourceGroup'

param location string = resourceGroup().location

param workspaceId string

param actionGroupId string

@description('Maintenance window start, local time in maintenanceTimeZone, format yyyy-MM-ddTHH:mm:ss')
param maintenanceFrom string

@description('Maintenance window end, same format')
param maintenanceUntil string

param maintenanceTimeZone string = 'Eastern Standard Time'

param tags object = {
  project: 'az104-gaps'
  environment: 'lab'
  owner: 'jeff'
  costCenter: 'CC-1001'
}

resource vmOps 'Microsoft.Compute/virtualMachines@2024-11-01' existing = {
  name: 'vm-ops'
}

// ─── VM insights: the same counter set the portal's VM insights DCR collects, into InsightsMetrics ────────
resource dcr 'Microsoft.Insights/dataCollectionRules@2024-03-11' = {
  name: 'dcr-vminsights-gaps'
  location: location
  tags: tags
  kind: 'Linux'
  properties: {
    description: 'VM insights performance data for the AZ-104 gap session'
    dataSources: {
      performanceCounters: [
        {
          name: 'VMInsightsPerfCounters'
          streams: [
            'Microsoft-InsightsMetrics'
          ]
          samplingFrequencyInSeconds: 60
          counterSpecifiers: [
            '\\VmInsights\\DetailedMetrics'
          ]
        }
      ]
    }
    destinations: {
      logAnalytics: [
        {
          name: 'law-monitoring-lab'
          workspaceResourceId: workspaceId
        }
      ]
    }
    dataFlows: [
      {
        streams: [
          'Microsoft-InsightsMetrics'
        ]
        destinations: [
          'law-monitoring-lab'
        ]
      }
    ]
  }
}

resource dcrAssociation 'Microsoft.Insights/dataCollectionRuleAssociations@2024-03-11' = {
  name: 'dcra-vm-ops-vminsights'
  scope: vmOps
  properties: {
    dataCollectionRuleId: dcr.id
  }
}

// ─── Two alert rules on the same event (a VM restart in this resource group) ────────
// Both e-mail ag-lab-ops. The maintenance alert processing rule below matches only the first one, so one restart
// should produce two fired alerts but only one e-mail.
var restartRules = [
  {
    name: 'alert-gaps-vm-restart'
    description: 'A VM in rg-az104-gaps was restarted (covered by the maintenance window rule)'
  }
  {
    name: 'alert-gaps-vm-restart-control'
    description: 'A VM in rg-az104-gaps was restarted (control: not covered by any alert processing rule)'
  }
]

resource restartAlerts 'Microsoft.Insights/activityLogAlerts@2020-10-01' = [for rule in restartRules: {
  name: rule.name
  location: 'global'
  tags: tags
  properties: {
    enabled: true
    description: rule.description
    scopes: [
      resourceGroup().id
    ]
    condition: {
      allOf: [
        {
          field: 'category'
          equals: 'Administrative'
        }
        {
          field: 'operationName'
          equals: 'Microsoft.Compute/virtualMachines/restart/action'
        }
        {
          field: 'status'
          containsAny: [
            'succeeded'
          ]
        }
      ]
    }
    actions: {
      actionGroups: [
        {
          actionGroupId: actionGroupId
        }
      ]
    }
  }
}]

// ─── Alert processing rule 1: suppress notifications during a one-time maintenance window ────────
// Microsoft Learn: a new or changed rule can take up to 30 minutes to take effect.
resource aprMaintenance 'Microsoft.AlertsManagement/actionRules@2021-08-08' = {
  name: 'apr-gaps-maintenance'
  location: 'global'
  tags: tags
  properties: {
    description: 'Suppress notifications for alert-gaps-vm-restart during the planned maintenance window'
    enabled: true
    scopes: [
      resourceGroup().id
    ]
    conditions: [
      {
        field: 'AlertRuleName'
        operator: 'Equals'
        values: [
          'alert-gaps-vm-restart'
        ]
      }
    ]
    schedule: {
      effectiveFrom: maintenanceFrom
      effectiveUntil: maintenanceUntil
      timeZone: maintenanceTimeZone
    }
    actions: [
      {
        actionType: 'RemoveAllActionGroups'
      }
    ]
  }
}

// ─── Alert processing rule 2: send Azure Backup's built-in alerts to the action group ────────
// Built-in backup alerts have no alert rule to attach an action group to; an alert processing rule is the
// documented way to get a notification for them.
resource aprBackup 'Microsoft.AlertsManagement/actionRules@2021-08-08' = {
  name: 'apr-gaps-backup-to-email'
  location: 'global'
  tags: tags
  properties: {
    description: 'Route Azure Backup built-in alerts in rg-az104-gaps to ag-lab-ops'
    enabled: true
    scopes: [
      resourceGroup().id
    ]
    conditions: [
      {
        field: 'MonitorService'
        operator: 'Equals'
        values: [
          'Azure Backup'
        ]
      }
    ]
    actions: [
      {
        actionType: 'AddActionGroups'
        actionGroupIds: [
          actionGroupId
        ]
      }
    ]
  }
}

output dcrId string = dcr.id
