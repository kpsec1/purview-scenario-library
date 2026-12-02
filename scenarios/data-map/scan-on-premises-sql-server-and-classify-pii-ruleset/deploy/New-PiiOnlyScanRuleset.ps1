#Requires -Version 7.0
<#
.SYNOPSIS
    Creates a custom, PII-only Data Map scan rule set for on-premises SQL Server (every system
    classification excluded except the ones you name to keep - U.S. Social Security Number and
    Credit Card Number by default) and reconciles an existing scan onto it.

.DESCRIPTION
    Extends scenarios/data-map/scan-on-premises-sql-server-and-classify/ - this script assumes
    that base scenario's deploy/New-OnPremisesSqlServerDataMapScan.ps1 has already provisioned the
    self-hosted integration runtime, registered the data source, and configured the credential-
    authenticated scan (System default scan rule set: name 'SqlServerDatabase', ~200 built-in
    sensitive information types - confirmed literal, see README.md Section 11). This scenario
    narrows that to a named allowlist, for organizations that want the faster, quieter scan a
    PII-scoped rule set gives them instead of Microsoft's full ~200-classification system set.

    Same pattern as the sibling scenarios/data-map/scan-azure-sql-and-classify-pii-ruleset/,
    scan-azure-synapse-and-classify-pii-ruleset/, and
    scan-azure-sql-managed-instance-and-classify-pii-ruleset/:

      1. GET the tenant's current classification type definitions (Data Map "Types" API,
         `type=CLASSIFICATION`) - the live, authoritative list of every system classification
         Microsoft Purview currently supports (tenant-wide, not source-type-specific). This script
         does NOT ship a hard-coded snapshot of that ~200-entry list - see README.md Section 11 and
         design.md Section 2 goal 1 for why.
      2. Compute the exclusion set: every classification whose name starts with the reserved
         `MICROSOFT.` namespace, minus whatever you pass to -RetainedSystemClassifications
         (defaults to SSN + Credit Card Number).
      3. PUT (create-or-replace) the custom SqlServerDatabaseScanRuleset object -
         `kind: SqlServerDatabase`, independently confirmed via THREE converging Microsoft sources
         in this build (the New-AzPurviewSqlServerDatabaseScanRulesetObject PowerShell reference,
         the Scan Rulesets - Get REST API reference, and the @azure-rest/purview-scanning JS SDK's
         TypeScript interface definitions - all fetched directly from learn.microsoft.com, which was
         reachable in this build's environment, unlike the Synapse/Managed Instance sibling builds).
         This `kind` string is IDENTICAL to the base scenario's own -ScanRulesetName default for the
         System ruleset and to the data source `kind` itself - see README.md Section 11: both the
         ruleset `kind` (confirmed by this build) and the System ruleset's literal resource `name`
         (confirmed by the base scenario's own later fragment, 2026-09-26) are now independently
         grounded.
      4. GET the existing scan object, then PUT it back with only `scanRulesetName`/
         `scanRulesetType` changed - preserves every other scan property (server endpoint, database
         name, collection, connectedVia integration-runtime reference, stored credential reference)
         exactly as the base scenario left it.

    Idempotent by construction: both PUTs are REST create-or-replace calls (same semantics as the
    base scenario's deploy script). Re-running with the same parameters reconciles the ruleset and
    the scan's ruleset reference to this script's current definition.

    Author-only reference code. Never connects to a live tenant unless you supply real credentials
    and omit -WhatIf.

.PARAMETER PurviewAccountName
    Name of the Microsoft Purview account (used to build https://<name>.purview.azure.com).

.PARAMETER TenantId
    Microsoft Entra tenant ID.

.PARAMETER AppId
    Application (client) ID of the service principal used to call the Purview Data Map REST API.
    Must hold the Data Source Administrator role on the target collection (docs/rbac-model.md
    Section 5). Microsoft Learn does not document a narrower role specific to scan rule sets.

.PARAMETER ClientSecret
    Client secret for -AppId, as a SecureString. Resolve from a vault at run time - never hard-code.

.PARAMETER DataSourceName
    Name of the data source object already registered by
    scenarios/data-map/scan-on-premises-sql-server-and-classify/deploy/
    New-OnPremisesSqlServerDataMapScan.ps1 (defaults to a sanitized form of the server endpoint in
    that base scenario).

.PARAMETER ScanName
    Name of the scan object to reconcile onto the new ruleset. Defaults to "<DataSourceName>-scan"
    to match the base scenario's default.

.PARAMETER ScanRulesetName
    Name for the custom scan rule set object. Defaults to 'SqlServerDatabase-PiiOnly'. Scan rule
    sets are account-wide objects, not scoped to a collection or a single scan (no
    `CollectionReferenceName`-equivalent parameter exists on the
    New-AzPurviewSqlServerDatabaseScanRulesetObject constructor - reference 1) - one PII-only
    ruleset can be reused by every on-premises SQL Server scan in the account that wants this same
    narrower scope.

.PARAMETER RetainedSystemClassifications
    System classifications to KEEP (i.e. exclude from the exclusion list). Defaults to
    U.S. Social Security Number and Credit Card Number - the same pair every Data Map PII-ruleset
    scenario in this repo uses.

.PARAMETER IncludedCustomClassificationRuleNames
    Optional. Names of pre-existing CUSTOM classification rules (created via the portal - no
    documented REST endpoint for authoring custom classification rules was found, see README.md
    Section 11) to include alongside the retained system classifications. Defaults to none.

.PARAMETER Description
    Free-text description stored on the scan rule set object. Defaults to a generated string
    naming the retained classifications.

.PARAMETER RunNow
    If supplied, starts an immediate Full scan run after the ruleset and scan are reconciled, so
    the narrower classification set takes effect on data already discovered by a prior run.

.PARAMETER ApiVersion
    Data Map REST API version to pin. Defaults to '2023-09-01', matching the base scenario and
    every sibling PII-ruleset scenario.

.PARAMETER WhatIf
    Standard PowerShell ShouldProcess dry-run. Reports every REST call that would be made -
    including the computed exclusion list - without sending any mutating (PUT) request. The
    classification type-definitions GET always runs (read-only), even under -WhatIf, so the
    reported exclusion list reflects the tenant's real current classifications.

.EXAMPLE
    ./New-PiiOnlyScanRuleset.ps1 -PurviewAccountName 'contoso-purview' -TenantId $TenantId `
        -AppId $AppId -ClientSecret $ClientSecret -DataSourceName 'sql01-contoso-local' -WhatIf

    Dry-run: fetches the tenant's live classification list, computes and prints the exclusion set,
    shows the ruleset PUT and the scan reconciliation PUT that would be made, changes nothing.

.EXAMPLE
    ./New-PiiOnlyScanRuleset.ps1 -PurviewAccountName 'contoso-purview' -TenantId $TenantId `
        -AppId $AppId -ClientSecret $ClientSecret -DataSourceName 'sql01-contoso-local' `
        -RetainedSystemClassifications @('MICROSOFT.GOVERNMENT.US.SOCIAL_SECURITY_NUMBER', `
            'MICROSOFT.FINANCIAL.CREDIT_CARD_NUMBER', 'MICROSOFT.GOVERNMENT.US.DRIVERS_LICENSE_NUMBER') `
        -RunNow

    Creates a three-classification ruleset (SSN, credit card, and U.S. driver's license number),
    reconciles the existing scan onto it, and starts an immediate full re-scan.

.NOTES
    GROUNDED (this build): the custom SqlServerDatabaseScanRuleset object shape and its
    `Kind: SqlServerDatabase` value were independently confirmed via direct fetch of THREE
    converging Microsoft sources, all reachable at learn.microsoft.com in this build's execution
    environment (unlike the Synapse/Managed Instance sibling builds, which hit EGRESS_BLOCKED and
    fell back to raw.githubusercontent.com):
      1. New-AzPurviewSqlServerDatabaseScanRulesetObject worked example -> Kind: SqlServerDatabase
      2. Scan Rulesets - Get REST reference -> SqlServerDatabaseScanRuleset.kind = "SqlServerDatabase"
      3. @azure-rest/purview-scanning JS SDK -> SqlServerDatabaseScanRuleset / (System) interfaces,
         both kind: "SqlServerDatabase"
    This is the SAME string as the base scenario's own -ScanRulesetName default and as the data
    source `kind` itself - consistent with the Azure SQL Database/Managed Instance siblings'
    simpler name-equals-kind pattern, NOT the Azure Synapse Analytics sibling's naming trap.

    CONFIRMED (maintenance pass, 2026-12-02 - closes a VERIFY this build left open, inherited from
    the base scenario): the System default scan rule set's literal resource `name` for this source
    type is 'SqlServerDatabase'. This build confirmed the ruleset `kind` discriminator (above); the
    base scenario's own README.md Section 11 separately confirmed (2026-09-26) the System ruleset's
    `name` via the Microsoft Learn System Scan Rulesets - Get REST reference's worked example, which
    shows a system scan ruleset's `name` is always identical to its `kind` - and `SqlServerDatabase`
    is a documented DataSourceType enum value in that same schema. See README.md Section 11 and
    reference 7 below.

    VERIFY (pilot tenant, before production use): whether `GET .../types/typedefs?type=CLASSIFICATION`
    paginates once a tenant has a very large number of custom classification rules on top of the
    ~200 system ones - no continuation-token field is documented on this response shape, and this
    script does not implement paging. Same open item every sibling PII-ruleset scenario in this
    repo carries.

    Sources (Microsoft Learn / Az.Purview module, verify before production use):
    1. New-AzPurviewSqlServerDatabaseScanRulesetObject (Az.Purview PowerShell module - confirms the
       Custom SqlServerDatabaseScanRuleset shape and Kind: SqlServerDatabase, direct fetch from
       learn.microsoft.com, this build):
       https://learn.microsoft.com/powershell/module/az.purview/new-azpurviewsqlserverdatabasescanrulesetobject
    2. Scan Rulesets - Get / Create Or Replace (API version 2023-09-01; confirms the
       SqlServerDatabaseScanRuleset object definition, kind literal, and generic call shape shared
       with every sibling source type; direct fetch this build):
       https://learn.microsoft.com/rest/api/purview/scanningdataplane/scan-rulesets/get
       https://learn.microsoft.com/rest/api/purview/scanningdataplane/scan-rulesets/create-or-replace
    3. SqlServerDatabaseScanRuleset / SqlServerDatabaseSystemScanRuleset interfaces
       (@azure-rest/purview-scanning JS SDK - confirms kind: "SqlServerDatabase" for BOTH the
       Custom and System ruleset variants, direct fetch this build):
       https://learn.microsoft.com/javascript/api/@azure-rest/purview-scanning/sqlserverdatabasescanruleset
       https://learn.microsoft.com/javascript/api/@azure-rest/purview-scanning/sqlserverdatabasesystemscanruleset
    4. New-AzPurviewSqlServerDatabaseCredentialScanObject (Az.Purview PowerShell module - confirms
       the scan object's field names; its own worked example uses an arbitrary custom ruleset name,
       not the System default):
       https://learn.microsoft.com/powershell/module/az.purview/new-azpurviewsqlserverdatabasecredentialscanobject
    5. Type - List (Types API; tenant-wide, source-type-agnostic; reused unchanged from the Azure
       SQL Database sibling's own direct fetch):
       https://learn.microsoft.com/rest/api/purview/catalogdataplane/types/get-all-type-definitions
    6. scenarios/data-map/scan-on-premises-sql-server-and-classify/ (base scenario this fragment
       extends; confirms SqlServerDatabaseCredential as the only compatible scan kind, and - per its
       own 2026-09-26 correction - the System ruleset's confirmed literal `name`):
       this repository.
    7. System Scan Rulesets - Get (REST reference, API version 2023-09-01 - worked example confirms
       a system scan ruleset's `name` equals its `kind`, e.g. kind: "AzureStorage" -> name:
       "AzureStorage"; SqlServerDatabase is a documented DataSourceType enum value in the same
       schema; direct fetch, maintenance pass 2026-12-02):
       https://learn.microsoft.com/rest/api/purview/scanningdataplane/system-scan-rulesets/get
#>
[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'Medium')]
param(
    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$PurviewAccountName,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$TenantId,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$AppId,

    [Parameter(Mandatory)]
    [SecureString]$ClientSecret,

    [Parameter(Mandatory)]
    [ValidateNotNullOrEmpty()]
    [string]$DataSourceName,

    [Parameter()]
    [string]$ScanName,

    [Parameter()]
    [ValidatePattern('^[A-Za-z0-9]+(-[A-Za-z0-9]+)*$')]
    [ValidateLength(3, 63)]
    [string]$ScanRulesetName = 'SqlServerDatabase-PiiOnly',

    [Parameter()]
    [string[]]$RetainedSystemClassifications = @(
        'MICROSOFT.GOVERNMENT.US.SOCIAL_SECURITY_NUMBER',
        'MICROSOFT.FINANCIAL.CREDIT_CARD_NUMBER'
    ),

    [Parameter()]
    [string[]]$IncludedCustomClassificationRuleNames = @(),

    [Parameter()]
    [string]$Description,

    [Parameter()]
    [switch]$RunNow,

    [Parameter()]
    [ValidateNotNullOrEmpty()]
    [string]$ApiVersion = '2023-09-01'
)

$ErrorActionPreference = 'Stop'

if (-not $ScanName) { $ScanName = "$DataSourceName-scan" }
if (-not $Description) {
    $Description = "PII-only scan rule set - retains only: $($RetainedSystemClassifications -join ', ')"
}

$endpoint = "https://$PurviewAccountName.purview.azure.com"

function Get-PurviewAccessToken {
    <#
        Client-credentials OAuth2 flow against the Data Map data-plane resource - one token is
        valid for both the /scan (Scanning) and /datamap (Types/Catalog) surfaces called below,
        per docs/automation-surface.md Section 3 (single "https://purview.azure.net" resource for
        the whole Data Map data plane).
    #>
    param(
        [Parameter(Mandatory)][string]$TenantId,
        [Parameter(Mandatory)][string]$AppId,
        [Parameter(Mandatory)][SecureString]$ClientSecret
    )
    $plainSecret = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto(
        [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($ClientSecret))
    try {
        $body = @{
            client_id     = $AppId
            client_secret = $plainSecret
            grant_type    = 'client_credentials'
            resource      = 'https://purview.azure.net'
        }
        $response = Invoke-RestMethod -Method Post `
            -Uri "https://login.microsoftonline.com/$TenantId/oauth2/token" -Body $body
        return $response.access_token
    }
    finally {
        $plainSecret = $null
    }
}

function Invoke-PurviewPut {
    param(
        [Parameter(Mandatory)][string]$Uri,
        [Parameter(Mandatory)][hashtable]$Body,
        [Parameter(Mandatory)][string]$Token,
        [Parameter(Mandatory)][string]$Description
    )
    if ($PSCmdlet.ShouldProcess($Description, "PUT $Uri")) {
        $json = $Body | ConvertTo-Json -Depth 10
        return Invoke-RestMethod -Method Put -Uri $Uri -Body $json -ContentType 'application/json' `
            -Headers @{ Authorization = "Bearer $Token" }
    }
    Write-Verbose "WhatIf: would PUT $Uri with body:`n$($Body | ConvertTo-Json -Depth 10)"
    return $null
}

$token = Get-PurviewAccessToken -TenantId $TenantId -AppId $AppId -ClientSecret $ClientSecret
$headers = @{ Authorization = "Bearer $token" }

# --- Step 1: read-only - fetch the tenant's live classification type definitions ---
Write-Host "Fetching current classification type definitions..." -ForegroundColor Cyan
$typeDefsUri = "$endpoint/datamap/api/atlas/v2/types/typedefs?type=CLASSIFICATION&api-version=$ApiVersion"
$typeDefs = Invoke-RestMethod -Method Get -Uri $typeDefsUri -Headers $headers

$systemClassifications = @($typeDefs.classificationDefs | Where-Object { $_.name -like 'MICROSOFT.*' } | Select-Object -ExpandProperty name)
if ($systemClassifications.Count -lt $RetainedSystemClassifications.Count) {
    throw "Only found $($systemClassifications.Count) MICROSOFT.* system classification(s) in the tenant's type definitions - expected at least $($RetainedSystemClassifications.Count) (the -RetainedSystemClassifications list). Refusing to build a ruleset from an implausibly short list; check the Types API response and -ApiVersion before re-running."
}

$missingRetained = $RetainedSystemClassifications | Where-Object { $_ -notin $systemClassifications }
if ($missingRetained) {
    Write-Warning "The following -RetainedSystemClassifications were not found in the tenant's current type definitions (typo, or Microsoft renamed/retired the classification?): $($missingRetained -join ', ')"
}

$excludedClassifications = @($systemClassifications | Where-Object { $_ -notin $RetainedSystemClassifications } | Sort-Object)
Write-Host "Tenant has $($systemClassifications.Count) system classification(s); retaining $($RetainedSystemClassifications.Count), excluding $($excludedClassifications.Count)." -ForegroundColor Cyan

# --- Step 2: read-only - confirm the target scan exists, and capture its current body ---
$scanUri = "$endpoint/scan/datasources/$DataSourceName/scans/$ScanName?api-version=$ApiVersion"
try {
    $existingScan = Invoke-RestMethod -Method Get -Uri $scanUri -Headers $headers
}
catch {
    if ($_.Exception.Response -and $_.Exception.Response.StatusCode -eq 404) {
        throw "Scan '$ScanName' on data source '$DataSourceName' was not found. This scenario reconciles an EXISTING scan onto a new ruleset - run scenarios/data-map/scan-on-premises-sql-server-and-classify/deploy/New-OnPremisesSqlServerDataMapScan.ps1 first (and confirm the SHIR node is registered/running and the credential object exists before -RunNow)."
    }
    throw
}

# Guard against reconciling a ruleset built for the 'SqlServerDatabase' data source type onto a
# same-named-but-wrong scan (e.g. a -ScanName/-DataSourceName typo colliding with an unrelated
# scan). Same Red Team-flagged guard every sibling PII-ruleset scenario already carries: the
# ruleset's `kind` must match the scan's own source type, and PUTting a mismatched
# scanRulesetName silently succeeds today - it only fails at scan RUN time, far away from the
# mistake that caused it. Unlike the Azure siblings, this source type has only ONE compatible scan
# kind (SqlServerDatabaseCredential) - no managed-identity variant exists at all.
$compatibleScanKinds = @('SqlServerDatabaseCredential')
if ($existingScan.kind -notin $compatibleScanKinds) {
    throw "Scan '$ScanName' has kind '$($existingScan.kind)', not '$($compatibleScanKinds -join '/')'. This scenario's scan rule set is kind 'SqlServerDatabase' and is only compatible with an on-premises SQL Server scan - refusing to reconcile a mismatched scan (double-check -DataSourceName/-ScanName)."
}

# --- Step 3: create or replace the custom scan rule set ---
# Scan rule sets are account-wide objects (design.md Section 2, goal 3) - two teams both defaulting
# to -ScanRulesetName 'SqlServerDatabase-PiiOnly' would silently clobber each other's retained-list
# choice via this create-or-replace PUT. Same guard every sibling scenario uses: warn loudly on a
# content change to a pre-existing ruleset (a brand-new ruleset, or a re-run with identical
# content, stays silent) so a shared-object overwrite is never invisible to the operator running
# this script.
$rulesetUri = "$endpoint/scan/scanrulesets/$ScanRulesetName?api-version=$ApiVersion"
$priorRuleset = $null
try {
    $priorRuleset = Invoke-RestMethod -Method Get -Uri $rulesetUri -Headers $headers
}
catch {
    if (-not ($_.Exception.Response -and $_.Exception.Response.StatusCode -eq 404)) { throw }
}
if ($priorRuleset) {
    $priorExcluded = @($priorRuleset.properties.excludedSystemClassifications)
    $added = @($excludedClassifications | Where-Object { $_ -notin $priorExcluded })
    $removed = @($priorExcluded | Where-Object { $_ -notin $excludedClassifications })
    if ($added -or $removed) {
        Write-Warning "Scan rule set '$ScanRulesetName' already exists with DIFFERENT content - this PUT will overwrite it (account-wide object, may be referenced by other scans). Newly excluded: $($added.Count). No longer excluded (now retained): $($removed.Count)$(if ($removed) { ' -> ' + ($removed -join ', ') })."
    }
}

$rulesetBody = @{
    kind            = 'SqlServerDatabase'
    scanRulesetType = 'Custom'
    properties      = @{
        description                           = $Description
        excludedSystemClassifications         = $excludedClassifications
        includedCustomClassificationRuleNames = @($IncludedCustomClassificationRuleNames)
    }
}
Invoke-PurviewPut -Uri $rulesetUri -Body $rulesetBody -Token $token `
    -Description "Custom scan rule set '$ScanRulesetName' ($($RetainedSystemClassifications.Count) classification(s) retained)" | Out-Null
Write-Host "Scan rule set '$ScanRulesetName' created/updated." -ForegroundColor Green

# --- Step 4: reconcile the existing scan onto the new ruleset (preserve every other property,
#     including the SHIR connectedVia reference and the stored credential reference) ---
$scanBody = @{
    kind       = $existingScan.kind
    properties = @{}
}
foreach ($prop in $existingScan.properties.PSObject.Properties) {
    $scanBody.properties[$prop.Name] = $prop.Value
}
$scanBody.properties['scanRulesetName'] = $ScanRulesetName
$scanBody.properties['scanRulesetType'] = 'Custom'

Invoke-PurviewPut -Uri $scanUri -Body $scanBody -Token $token `
    -Description "Scan '$ScanName' - reconcile onto ruleset '$ScanRulesetName'" | Out-Null
Write-Host "Scan '$ScanName' now references scan rule set '$ScanRulesetName' (Custom). SHIR/credential/server-endpoint properties preserved unchanged." -ForegroundColor Green

# --- Step 5 (optional): run the scan immediately so the narrower ruleset takes effect ---
if ($RunNow) {
    $runId = [guid]::NewGuid().ToString()
    $runUri = "$endpoint/scan/datasources/$DataSourceName/scans/${ScanName}:run?runId=$runId&scanLevel=Full&api-version=$ApiVersion"
    if ($PSCmdlet.ShouldProcess("Scan '$ScanName'", "Start immediate Full run (runId $runId)")) {
        Invoke-RestMethod -Method Post -Uri $runUri -Headers $headers | Out-Null
        Write-Host "Scan run started (runId: $runId). This will fail immediately if the self-hosted integration runtime node isn't registered/running - check the base scenario's README.md Section 7 check 2 first if it does. Poll validate/Test-PiiOnlyScanRuleset.ps1 or the portal for status." -ForegroundColor Cyan
    }
    else {
        Write-Verbose "WhatIf: would POST $runUri to start an immediate Full run."
    }
}

Write-Host "`nDone. Retained classifications: $($RetainedSystemClassifications -join ', ')" -ForegroundColor Cyan
