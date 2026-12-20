# Inspect actual declared save contracts and the previous source reader diagnostic.
# No native save functions invoked, no raw saves or header bodies exported.
$ErrorActionPreference='Stop'
$id=[Security.Principal.WindowsIdentity]::GetCurrent()
$p=[Security.Principal.WindowsPrincipal]::new($id)
if($env:USERNAME -ne 'ci-runner' -or $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Expected standard CI user'}
if(Test-Path -LiteralPath 'C:\UnrealCI\Recovery\active-native-run'){throw 'Recovery pending'}
if(Get-Process -Name 'GCMC-Win64-Shipping' -ErrorAction SilentlyContinue){throw 'Game must be closed'}
$base='C:\UnrealCI\Games\AbyssalLapidary\GCMC\Binaries\Win64\ue4ss\UHTHeaderDump'
$local='C:\UnrealCI\Tools\NativeResearch'
$out=Join-Path $env:RUNNER_TEMP "ale-contract-$env:GITHUB_RUN_ID"
New-Item -ItemType Directory -Path $out -Force | Out-Null
$index=Import-Csv -LiteralPath (Join-Path $local 'header-index.csv')
$names=@('GCMCCustomSaveGame.h','GCMCProtectedSave.h','GCMCSaveSafetySubsystem.h','GCMCProgressSave.h','MineralHunterSaveData.h','CharacterSubsystem.h','GCMCGameInstance.h','SaveSlotDiagnostics.h','EMSCustomSaveGame.h','EMSAsyncSaveGame.h','EMSAsyncLoadGame.h','EMSFunctionLibrary.h','EMSObject.h','EMSPluginSettings.h','EMSActorSaveInterface.h')
$report=[System.Collections.Generic.List[object]]::new()
foreach($e in $index){
    if(($e.path -split '[\\/]')[-1] -notin $names -or [long]$e.bytes -gt 1048576){continue}
    $raw=[IO.File]::ReadAllText((Join-Path $base $e.path))
    $fields=[System.Collections.Generic.List[object]]::new()
    $methods=[System.Collections.Generic.List[object]]::new()
    $access='unspecified'
    $annotation=''
    foreach($line in ($raw -split '\r?\n')){
        $line=$line.Trim()
        if($line -match '^(public|private|protected):$'){$access=$Matches[1];continue}
        if($line -match '^U(?:PROPERTY|FUNCTION)\((.*)\)'){$annotation=$line;continue}
        if($line -match '^(?:static\s+|virtual\s+)?(?<type>[\w:<>,*& ]+?)\s*(?<name>[A-Za-z_]\w*)\((?<args>[^;{}]*)\)\s*(?:const\s*)?(?:override\s*)?;'){
            $methods.Add([ordered]@{name=$Matches.name;returnType=$Matches.type.Trim();parameters=$Matches.args;access=$access;annotation=$annotation})
            $annotation=''
        }elseif($line -match '^(?<type>[\w:<>,*& ]+?)\s+(?<name>[A-Za-z_]\w*)\s*(?:\[[^\]]+\])?;'){
            if($Matches.type -notin 'class','struct','enum'){$fields.Add([ordered]@{name=$Matches.name;type=$Matches.type.Trim();access=$access;annotation=$annotation})}
            $annotation=''
        }
    }
    $report.Add([ordered]@{path=$e.path;fields=$fields.ToArray();methods=$methods.ToArray()})
}
$report.ToArray() | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $local 'save-contract-index.json')
$report.ToArray() | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $out 'save-contract.json')
foreach($r in $report){Write-Host "$($r.path) fields=$($r.fields.Count) methods=$($r.methods.Count)"}
# Check source diagnostic from the known previous snapshot, not any personal file.
$previous=Join-Path $local 'Snapshots\49983915153-1\sources.json'
if(Test-Path -LiteralPath $previous -PathType Leaf){
    $sources=Get-Content -LiteralPath $previous -Raw | ConvertFrom-Json
    $errors=@($sources.errors | ForEach-Object {[ordered]@{field=$_.field;error=$_.error;source=$_.source}})
    $summary=[ordered]@{sourceRun='49983915153';errors=$errors;merchants=@($sources.merchants).Count;lines=@($sources.lines).Count;ores=@($sources.ores).Count}
    $summary | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $out 'source-diagnostic.json')
    Write-Host ($summary | ConvertTo-Json -Depth 6 -Compress)
}else{Write-Warning 'Known prior runtime source snapshot missing'}
Write-Host 'Save declarations inspected only; no persistence or progression calls made.'
