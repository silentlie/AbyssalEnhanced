# Test the actual harness functions without launching Unreal or modifying files.
$ErrorActionPreference='Stop'
$tokens=$null; $errors=$null
$ast=[System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'run-native.ps1'),[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw ($errors | Out-String) }
foreach ($functionName in @('Wait-State','Test-TargetRect','Target')) {
    $node=$ast.Find({param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $functionName},$true)
    if (!$node) { throw "Missing function $functionName" }
    . ([scriptblock]::Create($node.Extent.Text))
}
$script:gameProcess=[pscustomobject]@{HasExited=$false}
$script:gameProcess | Add-Member -MemberType ScriptMethod -Name Refresh -Value {}
$script:fixtureState='{"tick":90,"ui":{"targets":{"reset":{"source":"slot","x":0.42,"y":0.31,"w":0.09,"h":0.05,"hovered":true,"pressed":true},"search":{"source":"slot","x":0.41,"y":0.255,"w":0.1,"h":0.05,"hovered":false,"pressed":false}},"query":"Amethyst","active":true,"count":1}}' | ConvertFrom-Json
function Read-State { return $script:fixtureState }
function Pass($description) { Write-Host "PASS $description" }
$name='Geometry reset'
$description='incorrect description'
$widget='search'
$t=Target 'reset'
if ($t.x -ne 0.42 -or $t.source -ne 'slot') { throw 'Incorrect reset target' }
if (Test-TargetRect $script:fixtureState 'Geometry reset') { throw 'Invalid target accepted' }
$t=Target 'search'
if ($t.x -ne 0.41) { throw 'Incorrect search target' }
Wait-State 'Hover reset' {param($state,$targetWidget,$previousTick) $state.tick -gt $previousTick -and $state.ui.targets.PSObject.Properties[$targetWidget].Value.hovered -eq $true} 1 @('reset',89) | Out-Null
Wait-State 'Search Amethyst' {param($state,$query) $state.ui.active -and $state.ui.query -eq $query -and $state.ui.count -gt 0} 1 @('Amethyst') | Out-Null
Write-Host 'PASS predicate argument binding and slot target regression'

. (Join-Path $PSScriptRoot 'visual.ps1')
$baseline=@(1..48)
$d=Compare-VisualSignature $baseline $baseline
if($d.reviewRequired -or $d.meanAbsoluteDifference -ne 0){throw 'Identical signature marked changed'}
$d=Compare-VisualSignature @(1..48 | ForEach-Object {$_+50}) $baseline
if(!$d.reviewRequired -or $d.largeTiles -ne 48){throw 'Major visual change missed'}
Write-Host 'PASS visual sentinel positive and negative cases'
