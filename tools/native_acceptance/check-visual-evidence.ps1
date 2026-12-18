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
$base=@('02-catalogue','gem-hero','03-search','04-comparison','filter-licence','search-empty','read-commissions','read-inventory','read-extraction','read-faceting','read-automation','tab-settings','06-fallback')
$compact=@('compact-catalogue','compact-gem-hero','compact-commissions','compact-inventory','compact-extraction','compact-faceting','compact-automation','compact-settings','compact-licence-filter','compact-search','compact-comparison','read-compact-commissions','read-compact-inventory','read-compact-extraction','read-compact-faceting','read-compact-automation')
foreach($key in @('family','rank','colour','sort')){$base+=@("combo-$key-open","filter-$key");$compact+=@("combo-compact-$key-open","filter-compact-$key")}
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
[ordered]@{candidate=$result.candidate;recoveryPending=$false;requiredScreenshots=$items.Count;assertionMilestones=@($result.passed).Count;imageIntegrity='pass';visualReview='required';screenshots=$items.ToArray()} | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $out 'acceptance-evidence.json')
Write-Host "PASS visual evidence integrity: $($items.Count) required native images; review actual appearance before approval."
