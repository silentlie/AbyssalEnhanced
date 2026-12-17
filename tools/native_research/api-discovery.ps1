# Targeted reflected API inventory. No function calls, no game/save mutation.
$ErrorActionPreference='Stop'
$id=[Security.Principal.WindowsIdentity]::GetCurrent()
$p=[Security.Principal.WindowsPrincipal]::new($id)
if($env:USERNAME -ne 'ci-runner' -or $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Expected standard CI user'}
if(Test-Path -LiteralPath 'C:\UnrealCI\Recovery\active-native-run'){throw 'Recovery pending'}
if(Get-Process -Name 'GCMC-Win64-Shipping' -ErrorAction SilentlyContinue){throw 'Game must be closed'}
$base='C:\UnrealCI\Games\AbyssalLapidary\GCMC\Binaries\Win64\ue4ss\UHTHeaderDump'
$out=Join-Path $env:RUNNER_TEMP "ale-api-$env:GITHUB_RUN_ID"
New-Item -ItemType Directory -Path $out -Force | Out-Null
$index=Import-Csv -LiteralPath 'C:\UnrealCI\Tools\NativeResearch\header-index.csv'
$pattern='(?i)save|serializ|licen[cs]e|progression|character(subsystem|data)|gameinstance|compression'
$results=[System.Collections.Generic.List[object]]::new()
foreach($entry in $index){
    if($entry.path -notmatch '(?i)(^|[\\/])(GCMC|Lapidary|GCMCGame)([\\/]|$)' -or [long]$entry.bytes -gt 2097152){continue}
    $full=Join-Path $base $entry.path
    $raw=[IO.File]::ReadAllText($full)
    if($raw -notmatch $pattern){continue}
    # Generated declarations are evidence of API presence, not proof of semantics.
    # Export only names/types and bounded declaration summaries.
    $classes=@([regex]::Matches($raw,'(?m)^\s*(?:class|struct)\s+(?:[A-Z0-9_]+_API\s+)?([A-Za-z_]\w*)\s*(?::[^{\r\n]+)?\s*(?:\r?\n)?\{') | ForEach-Object {$_.Groups[1].Value} | Sort-Object -Unique)
    $methods=@([regex]::Matches($raw,'(?m)^\s*(?:static\s+|virtual\s+)?(?<ret>[\w:<>,*&\s]+?)\s+(?<name>[A-Za-z_]\w*)\s*\((?<params>[^;{}\r\n]*)\)\s*(?:const\s*)?(?:override\s*)?;') | Where-Object {$_.Groups['name'].Value -match $pattern} | ForEach-Object {
        [ordered]@{name=$_.Groups['name'].Value;returnType=$_.Groups['ret'].Value.Trim();parameters=$_.Groups['params'].Value.Trim()}
    } | Select-Object -First 35)
    $fields=@([regex]::Matches($raw,'(?m)^\s*(?<type>[\w:<>,*&\s]+?)\s+(?<name>[A-Za-z_]\w*)\s*(?:\[[^\]]+\])?\s*;') | Where-Object {$_.Groups['name'].Value -match $pattern} | ForEach-Object {[ordered]@{name=$_.Groups['name'].Value;type=$_.Groups['type'].Value.Trim()}} | Select-Object -First 35)
    if($methods.Count -or $fields.Count){$results.Add([ordered]@{path=$entry.path;classes=$classes;methods=$methods;fields=$fields})}
}
$results.ToArray() | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path 'C:\UnrealCI\Tools\NativeResearch' 'save-api-index.json')
$priority=@($results.ToArray() | Where-Object {$_.path -match $pattern} | Select-Object -First 60)
[ordered]@{matchedFiles=$results.Count;priority=$priority;note='Declarations only; no save functions invoked or fields written.'} | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $out 'save-api.json')
Write-Host "Matched API header files: $($results.Count)"
foreach($item in $priority){Write-Host "$($item.path): methods=$(@($item.methods | ForEach-Object {$_.name}) -join ',') fields=$(@($item.fields | ForEach-Object {$_.name}) -join ',')"}
# Check native UMG declarations independently of runtime reflection.
$combo=@($index | Where-Object {($_.path -split '[\\/]')[-1] -eq 'ComboBoxString.h'})
$comboReport=@(foreach($entry in $combo){
    $raw=[IO.File]::ReadAllText((Join-Path $base $entry.path))
    [ordered]@{path=$entry.path;methods=@([regex]::Matches($raw,'\b(?:IsOpen|GetSelectedIndex|GetSelectedOption|GetOptionCount|GetOptionAtIndex|HasKeyboardFocus|SetSelectedIndex)\b') | ForEach-Object {$_.Value} | Sort-Object -Unique)}
})
$comboReport | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $out 'combo-api.json')
Write-Host ($comboReport | ConvertTo-Json -Depth 5 -Compress)
