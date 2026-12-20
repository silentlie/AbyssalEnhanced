# Evidence integrity gate, not a substitute for human visual review.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Drawing
$out=Join-Path $env:RUNNER_TEMP "ale-native-$env:GITHUB_RUN_ID-$env:GITHUB_RUN_ATTEMPT"
$result=Get-Content -LiteralPath (Join-Path $out 'result.json') -Raw | ConvertFrom-Json
if($result.recoveryPending){throw 'Original game recovery pending'}
$expectedCandidate=$env:ALE_EXPECTED_CANDIDATE
if($expectedCandidate -notmatch '^[0-9a-fA-F]{40}$'){throw 'Require an explicit pinned ALE_EXPECTED_CANDIDATE SHA'}
if($result.candidate -ne $expectedCandidate){throw 'Wrong production candidate'}
if($result.passed -notcontains 'Compact interactive acceptance'){throw 'Compact interaction checks incomplete'}
$base=@('02-catalogue','gem-hero','03-search','04-comparison','filter-licence','search-empty','read-commissions','read-inventory','read-extraction','read-faceting','read-automation','tab-settings','06-fallback','preview-native-a','preview-native-b')
$compact=@('compact-catalogue','compact-gem-hero','compact-commissions','compact-inventory','compact-extraction','compact-faceting','compact-automation','compact-settings','compact-licence-filter','compact-search','compact-comparison','read-compact-commissions','read-compact-inventory','read-compact-extraction','read-compact-faceting','read-compact-automation')
foreach($key in @('family','rank','colour','sort')){$base+=@("combo-$key-open","filter-$key");$compact+=@("combo-compact-$key-open","filter-compact-$key")}
foreach($milestone in @('Mineral unlock restrictions validated against genuine game state','Private 3D preview screenshot comparison verified')){
    if($result.passed -notcontains $milestone){throw "Missing acceptance milestone: $milestone"}
}
$items=[System.Collections.Generic.List[object]]::new()
foreach($group in @(@{names=$base;width=1280;height=800},@{names=$compact;width=960;height=540})){
    foreach($name in $group.names){
        $file=Join-Path $out "$name.png"
        if(!(Test-Path -LiteralPath $file -PathType Leaf)){throw "Missing required screenshot $name"}
        $b=[Drawing.Bitmap]::new($file)
        try{
            if($b.Width -ne $group.width -or $b.Height -ne $group.height){throw "Wrong capture size $name : $($b.Width)x$($b.Height)"}
            $colors=[Collections.Generic.HashSet[int]]::new()
            for($x=0;$x -lt $b.Width;$x+=17){for($y=0;$y -lt $b.Height;$y+=17){[void]$colors.Add($b.GetPixel($x,$y).ToArgb())}}
            if($colors.Count -lt 8){throw "Blank required screenshot $name"}
            $items.Add([ordered]@{name=$name;width=$b.Width;height=$b.Height;sampledColors=$colors.Count;sha256=(Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash})
        }finally{$b.Dispose()}
    }
}
# Independent specimen-comparison gate: the two private-preview captures must
# differ inside the render-target image region, even if the harness comparison
# step were removed. Sampled pixels must not be identical.
$imgA=[Drawing.Bitmap]::new((Join-Path $out 'preview-native-a.png'))
$imgB=[Drawing.Bitmap]::new((Join-Path $out 'preview-native-b.png'))
try{
    $x0=[int]($imgA.Width*0.33);$x1=[int]($imgA.Width*0.67)
    $y0=[int]($imgA.Height*0.20);$y1=[int]($imgA.Height*0.61)
    $different=0;$sampled=0
    for($x=$x0;$x -lt $x1;$x+=7){for($y=$y0;$y -lt $y1;$y+=7){
        $sampled++
        if($imgA.GetPixel($x,$y).ToArgb() -ne $imgB.GetPixel($x,$y).ToArgb()){$different++}
    }}
    if($sampled -le 0){throw 'Empty preview comparison region'}
    if($different -eq 0){throw 'Private preview captures are pixel-identical in the render region'}
    $comparison=Join-Path $out 'ui-preview-comparison.json'
    $comparisonRecord=if(Test-Path -LiteralPath $comparison -PathType Leaf){Get-Content -LiteralPath $comparison -Raw | ConvertFrom-Json -Depth 6}else{$null}
    # The harness record must exist and carry non-blank region evidence plus a
    # genuine specimen difference; a vacuous 'pixels differ' pass is rejected.
    if(!$comparisonRecord){throw 'Missing ui-preview-comparison.json record'}
    if([int]$comparisonRecord.regionDistinctA -lt 8 -or [int]$comparisonRecord.regionDistinctB -lt 8){throw 'Preview capture render regions were blank in the harness record'}
    if([double]$comparisonRecord.panelFractionA -lt 0.9 -or [double]$comparisonRecord.panelFractionB -lt 0.9){throw 'Preview captures lack the composited panel frame'}
    if([double]$comparisonRecord.differenceFraction -le 0){throw 'Preview comparison record reports no specimen difference'}
}finally{$imgA.Dispose();$imgB.Dispose()}
[ordered]@{candidate=$result.candidate;recoveryPending=$false;requiredScreenshots=$items.Count;assertionMilestones=@($result.passed).Count;imageIntegrity='pass';previewComparisonDifferentPixels=$different;previewComparisonRecord=$comparisonRecord;visualReview='required';screenshots=$items.ToArray()} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $out 'acceptance-evidence.json')
Write-Host "PASS visual evidence integrity: $($items.Count) required native images; preview region differs in $different/$sampled sampled pixels; review actual appearance before approval."
