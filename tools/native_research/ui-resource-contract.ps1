# Read-only local UI/asset contracts. No raw game assets or header bodies exported.
$ErrorActionPreference='Stop'
$id=[Security.Principal.WindowsIdentity]::GetCurrent()
$p=[Security.Principal.WindowsPrincipal]::new($id)
if($env:USERNAME -ne 'ci-runner' -or $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Expected standard CI user'}
if(Test-Path -LiteralPath 'C:\UnrealCI\Recovery\active-native-run'){throw 'Recovery pending'}
if(Get-Process -Name 'GCMC-Win64-Shipping' -ErrorAction SilentlyContinue){throw 'Game must be closed'}
$local='C:\UnrealCI\Tools\NativeResearch'
$base='C:\UnrealCI\Games\AbyssalLapidary\GCMC\Binaries\Win64\ue4ss\UHTHeaderDump'
$out=Join-Path $env:RUNNER_TEMP "ale-ui-contract-$env:GITHUB_RUN_ID"
New-Item -ItemType Directory -Path $out -Force | Out-Null
$index=Import-Csv -LiteralPath (Join-Path $local 'header-index.csv')
$headers=@('Image.h','Border.h','TextBlock.h','SlateBrush.h','SlateFontInfo.h','ComboBoxString.h','AssetRegistryHelpers.h','AssetRegistry.h','AssetData.h','CommonButtonBase.h','CommonButtonStyle.h','CommonTextStyle.h','WidgetBlueprintGeneratedClass.h','Material.h','MaterialInterface.h','Texture2D.h','Font.h','FontFace.h','WidgetTree.h','WidgetLayoutLibrary.h')
$terms='(?i)\b(SetBrushFromTexture|SetBrushFromAsset|SetBrushFromMaterial|SetBrushFromSoftTexture|SetBrush|GetBrush|SetFont|FontObject|ResourceObject|GetAssetRegistry|GetAssetsByPath|GetAssetsByClass|GetAllAssets|GetAsset|GetSoftObjectPath|GetObjectPathString|AssetClassPath|PackageName|AssetName|GetAllWidgets|GetWidgetFromName|GetViewportScale|GetViewportSize|Blueprint_GetSizeX|Blueprint_GetSizeY|MaterialDomain|MD_UI|ComboButtonStyle|SetStyle|SetWidgetStyle)\b'
$contracts=[System.Collections.Generic.List[object]]::new()
foreach($e in $index){
    if(($e.path -split '[\\/]')[-1] -notin $headers -or [long]$e.bytes -gt 1048576){continue}
    $raw=[IO.File]::ReadAllText((Join-Path $base $e.path))
    $members=@([regex]::Matches($raw,$terms)|ForEach-Object {$_.Value}|Sort-Object -Unique)
    $contracts.Add([ordered]@{path=$e.path;symbols=$members})
}
$gameUi=@($index|Where-Object {$_.path -match '^(GCMC|Lapidary|GCMCGame)[\\/]' -and $_.path -match '(?i)widget|hud|icon|style|font|codex|inventory|facet|texture|menu'}|ForEach-Object {$_.path})
$mineralPath=Join-Path $local 'Snapshots\50007817958-1\catalogue.json'
$refs=@()
if(Test-Path -LiteralPath $mineralPath -PathType Leaf){
    $cat=Get-Content -LiteralPath $mineralPath -Raw | ConvertFrom-Json
    $refs=@($cat.minerals|Where-Object {$_.Texture}|ForEach-Object {[ordered]@{id=$_.id;name=$_.MineralName;texture=$_.Texture;gemRank=$_.GemRank}})
}
$report=[ordered]@{scope='local generated declarations and existing CI snapshot metadata only';contracts=$contracts.ToArray();gameUiHeaderCount=$gameUi.Count;gameUiHeaders=@($gameUi|Select-Object -First 160);mineralTextureReferences=$refs.Count;mineralReferenceSamples=@($refs|Select-Object -First 24)}
$report | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $out 'ui-resource-contract.json')
$report | ConvertTo-Json -Depth 7 | Set-Content -LiteralPath (Join-Path $local 'ui-resource-contract.json')
Write-Host "UI declarations: $($contracts.Count); relevant game headers: $($gameUi.Count); mineral texture refs: $($refs.Count)"
foreach($c in $contracts){Write-Host "$($c.path): $($c.symbols -join ', ')"}
Write-Host 'No game asset files exported or modified.'
