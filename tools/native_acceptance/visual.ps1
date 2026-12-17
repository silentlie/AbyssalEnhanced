# Coarse visual regression sentinel. No screenshot pixels stored in Git.
# Reference: successful native run 49943571696, candidate 3898e1f, licence 1, 1280x800.
$script:visualReference=@{
 '02-catalogue'=@(62,55,43,45,49,43,62,64,196,197,188,161,179,171,168,155,190,183,183,190,141,117,118,129,140,144,143,152,90,40,47,40,163,163,158,163,84,47,42,40,178,174,170,179,100,70,70,70)
 '04-comparison'=@(62,55,43,45,49,43,62,64,196,197,188,161,179,171,172,153,190,190,183,190,142,123,118,132,162,150,162,163,86,44,65,61,190,190,190,190,77,58,100,40,190,190,190,190,105,81,98,70)
 'tab-settings'=@(64,55,43,45,49,43,62,73,145,167,160,181,137,130,130,130,126,134,148,173,72,59,59,40,150,166,156,187,67,51,63,41,190,190,190,190,52,66,44,40,190,190,190,190,100,100,100,100)
}
function Get-VisualSignature($bitmap) {
    for($row=0;$row -lt 6;$row++) {
        for($col=0;$col -lt 8;$col++) {
            $sum=0.0
            for($j=0;$j -lt 5;$j++) {
                for($i=0;$i -lt 5;$i++) {
                    $x=[int][Math]::Floor($bitmap.Width*(0.08+0.84*($col+($i+0.5)/5)/8))
                    $y=[int][Math]::Floor($bitmap.Height*(0.05+0.89*($row+($j+0.5)/5)/6))
                    $p=$bitmap.GetPixel($x,$y); $sum+=($p.R+$p.G+$p.B)/3
                }
            }
            [int][Math]::Floor($sum/25+0.5)
        }
    }
}
function Compare-VisualSignature([int[]]$actual,[int[]]$reference) {
    if($actual.Count -ne 48 -or $reference.Count -ne 48){throw 'Invalid visual signature'}
    $diff=@(for($i=0;$i -lt 48;$i++){[Math]::Abs($actual[$i]-$reference[$i])})
    $mean=($diff | Measure-Object -Average).Average
    $large=@($diff | Where-Object {$_ -ge 35}).Count
    [ordered]@{meanAbsoluteDifference=[Math]::Round($mean,2);largeTiles=$large;reviewRequired=($mean -gt 12 -or $large -gt 6)}
}
function Record-Visual($name,$bitmap,$licence) {
    $sig=@(Get-VisualSignature $bitmap)
    $entry=[ordered]@{name=$name;width=$bitmap.Width;height=$bitmap.Height;licence=$licence;signature=$sig;reference='none';reviewRequired=$false}
    if($licence -eq 1 -and $bitmap.Width -eq 1280 -and $bitmap.Height -eq 800 -and $script:visualReference.ContainsKey($name)){
        $d=Compare-VisualSignature $sig $script:visualReference[$name]
        $entry.reference='49943571696';$entry.meanAbsoluteDifference=$d.meanAbsoluteDifference;$entry.largeTiles=$d.largeTiles;$entry.reviewRequired=$d.reviewRequired
        if($d.reviewRequired){Write-Warning "Visual change requires review: $name mean=$($d.meanAbsoluteDifference) tiles=$($d.largeTiles)"}
        else{Write-Host "Visual sentinel within tolerance: $name mean=$($d.meanAbsoluteDifference) tiles=$($d.largeTiles)"}
    }
    $script:visualResults.Add($entry)
}
