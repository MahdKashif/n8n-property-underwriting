<#
.SYNOPSIS
  Demo / smoke test for the n8n property underwriting pipeline.

.EXAMPLE
  .\demo.ps1                     # full demo: new lead, invalid lead, duplicate, missing token
  .\demo.ps1 -Scenario lead      # just underwrite one lead
  .\demo.ps1 -Scenario lead -Address "455 S High St" -City Columbus -Zip 43215 -AskingPrice 140000

  Reads WEBHOOK_TOKEN from .env (see .env.example).
#>
param(
  [ValidateSet("all", "lead", "invalid", "duplicate", "unauthorized")]
  [string]$Scenario = "all",
  [string]$Address = "3456 Kohr Blvd",
  [string]$City = "Columbus",
  [string]$State = "OH",
  [string]$Zip = "43224",
  [int]$Sqft = 1200,
  [int]$YearBuilt = 1995,
  [int]$AskingPrice = 62000,
  [ValidateSet("good", "fair", "poor")]
  [string]$Condition = "good",
  [string]$Url = "http://localhost:5678/webhook/lead-intake"
)

$ErrorActionPreference = "Stop"
$envFile = Join-Path $PSScriptRoot ".env"
if (-not (Test-Path $envFile)) { throw "Missing .env - copy .env.example to .env and fill it in." }
$token = (Get-Content $envFile | Where-Object { $_ -match '^WEBHOOK_TOKEN=' }) -replace '^WEBHOOK_TOKEN=', ''
if (-not $token) { throw "WEBHOOK_TOKEN is empty in .env" }

function Send-Lead([hashtable]$Lead, [string]$Title, [bool]$WithToken = $true) {
  Write-Host ""
  Write-Host "=== $Title ===" -ForegroundColor Cyan
  $headers = @{}
  if ($WithToken) { $headers["x-webhook-secret"] = $token }
  $sw = [Diagnostics.Stopwatch]::StartNew()
  try {
    $r = Invoke-RestMethod -Uri $Url -Method Post -ContentType "application/json" `
      -Headers $headers -Body ($Lead | ConvertTo-Json) -TimeoutSec 180
    Write-Host "HTTP 200 in $([math]::Round($sw.Elapsed.TotalSeconds,1))s" -ForegroundColor Green
    Write-Host ($r | ConvertTo-Json -Depth 5)
  } catch {
    $code = $_.Exception.Response.StatusCode.value__
    Write-Host "HTTP $code in $([math]::Round($sw.Elapsed.TotalSeconds,1))s" -ForegroundColor Yellow
    $msg = $_.ErrorDetails.Message
    if (-not $msg) { $msg = $_.Exception.Message }
    Write-Host $msg
  }
}

$lead = @{
  address = $Address; city = $City; state = $State; zip = $Zip
  beds = 3; baths = 2; sqft = $Sqft; yearBuilt = $YearBuilt
  askingPrice = $AskingPrice; condition = $Condition; notes = "motivated seller"
}

if ($Scenario -in "all", "lead") { Send-Lead $lead "1. New lead -> validate, enrich, underwrite, AI strategy, Notion" }
if ($Scenario -in "all", "invalid") {
  Send-Lead @{ address = "1 Test St"; city = "Columbus"; state = "Ohio"; zip = "43215"; yearBuilt = 1990; askingPrice = "abc" } `
    "2. Invalid lead -> rejected before any API is called"
}
if ($Scenario -in "all", "duplicate") { Send-Lead $lead "3. Same lead again -> duplicate, no API quota spent" }
if ($Scenario -in "all", "unauthorized") { Send-Lead $lead "4. No token -> refused" $false }
