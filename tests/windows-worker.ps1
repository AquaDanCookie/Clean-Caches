# Checks the administrator prompt logic without a UAC dialog. A GitHub runner
# is already elevated, so the real worker process starts without asking.
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true') { throw 'This test only runs in GitHub Actions.' }

$ScriptPath = [string]$args[0]
$tree = [Management.Automation.Language.Parser]::ParseFile($ScriptPath, [ref]$null, [ref]$null)
$functions = $tree.FindAll({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] }, $false)
foreach ($function in $functions) { . ([scriptblock]::Create($function.Extent.Text)) }

$script:Records = @()
$script:Starts = 0
$script:PipeWriter = $null
$DryRun = $false; $NoSystem = $false
$failed = 0
function Check([string]$What, [bool]$Ok) {
    if ($Ok) { Write-Host "ok    $What" } else { Write-Host "FAIL  $What"; $script:failed++ }
}
function Show-Record([string]$Kind, [string]$Text, [string]$More) { $script:Records += "${Kind}: $Text" }
function Write-Screen { }

$ran = Invoke-Worker
$script:Records | ForEach-Object { Write-Host "      $_" }
Check 'the worker runs and reports three steps' ($ran -and @($script:Records -like 'banner:*').Count -eq 3)
Check 'the worker finishes without a problem' (-not @($script:Records -like 'fail:*').Count)

function Start-Worker([string]$PipeName) { $script:Starts++; throw 'The operation was canceled by the user.' }
$script:Records = @()
Check 'a declined prompt returns without running' (-not (Invoke-Worker))
Check 'a declined prompt is not repeated' ($script:Starts -eq 1 -and @($script:Records -like 'warn:*refused*').Count -eq 1)

function Test-Administrator { $false }
function Read-Host { $script:Asked++; $script:Reply }
$script:Asked = 0
function Test-Interactive { $false }
Check 'nobody present: no prompt' ((Get-SystemMode) -eq 'skip' -and $script:Asked -eq 0)
function Test-Interactive { $true }
$script:Reply = 'n'
Check 'answering no skips the system steps' ((Get-SystemMode) -eq 'skip' -and $script:Asked -eq 1)
$script:Reply = ''
Check 'Enter starts the worker' ((Get-SystemMode) -eq 'worker')
$DryRun = $true; $script:Asked = 0
Check 'a dry run never prompts' ((Get-SystemMode) -eq 'here' -and $script:Asked -eq 0)
$DryRun = $false; $NoSystem = $true
Check '-NoSystem never prompts' ((Get-SystemMode) -eq 'skip' -and $script:Asked -eq 0)
exit $failed
