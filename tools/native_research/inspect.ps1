# Read-only discovery on the dedicated game VM. No raw saves, headers or assets uploaded.
$ErrorActionPreference='Stop'
$id=[Security.Principal.WindowsIdentity]::GetCurrent()
$p=[Security.Principal.WindowsPrincipal]::new($id)
if($env:USERNAME -ne 'ci-runner' -or $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)){throw 'Expected standard CI user'}
if(Test-Path -LiteralPath 'C:\UnrealCI\Recovery\active-native-run'){throw 'Recovery pending'}
if(Get-Process -Name 'GCMC-Win64-Shipping' -ErrorAction SilentlyContinue){throw 'Game must be closed for consistent research'}
$base='C:\UnrealCI\Games\AbyssalLapidary'
$headers=Join-Path $base 'GCMC\Binaries\Win64\ue4ss\UHTHeaderDump'
$fixture='C:\UnrealCI\Fixtures\Workshop\SaveGames\Lapidary'
$local='C:\UnrealCI\Tools\NativeResearch'
$out=Join-Path $env:RUNNER_TEMP "ale-research-$env:GITHUB_RUN_ID"
New-Item -ItemType Directory -Path $local,$out -Force | Out-Null
# Index every header by relative path. Only targeted identifier evidence leaves the VM.
$index=@(Get-ChildItem -LiteralPath $headers -Recurse -File -Filter '*.h' | Where-Object {!($_.Attributes -band [IO.FileAttributes]::ReparsePoint)} | ForEach-Object {
    [pscustomobject]@{path=[IO.Path]::GetRelativePath($headers,$_.FullName);bytes=$_.Length}
})
if(!$index.Count){throw 'Header index is empty'}
$index | Export-Csv -LiteralPath (Join-Path $local 'header-index.csv') -NoTypeInformation
$terms='(?i)licen[cs]e|savegame|save(slot|data|system|manager)|lapidary|commission|quest|inventory|mineral|gemstone|faceting|extraction|workshop'
# Prefer game modules over generic Engine headers. Match names and identifier tokens, not source bodies.
$gameHeaders=@($index | Where-Object {$_.path -match '(?i)(^|[\\/])(GCMC|Lapidary|GCMCGame)([\\/]|$)'})
$selected=@($gameHeaders | Where-Object {$_.path -match $terms})
$symbols=[System.Collections.Generic.List[object]]::new()
foreach($entry in $gameHeaders){
    if($entry.bytes -gt 2097152){continue}
    $full=Join-Path $headers $entry.path
    $raw=[IO.File]::ReadAllText($full)
    $hits=@([regex]::Matches($raw,'\b[A-Za-z_][A-Za-z0-9_]*\b') | ForEach-Object {$_.Value} | Where-Object {$_ -match $terms} | Sort-Object -Unique)
    if($hits.Count){$symbols.Add([ordered]@{path=$entry.path;identifiers=@($hits | Select-Object -First 60)})}
}
$symbols.ToArray() | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $local 'game-symbols.json')
$modules=@($index | Group-Object {($_.path -split '[\\/]')[0]} | Sort-Object Count -Descending | Select-Object -First 30 Name,Count)
$summary=[ordered]@{headerCount=$index.Count;gameModuleHeaderCount=$gameHeaders.Count;matchingGameHeaderNames=@($selected.path | Select-Object -First 150);modules=$modules;matchingGameSymbolFiles=$symbols.Count;targetedSymbols=@($symbols.ToArray() | Where-Object {$_.path -match '(?i)licen[cs]e|save|player|gameinstance'} | Select-Object -First 35)}
$summary | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $out 'headers.json')
function Entropy([byte[]]$bytes){
    if(!$bytes.Length){return 0}
    $freq=[int[]]::new(256)
    foreach($b in $bytes){$freq[$b]++}
    $h=0.0
    foreach($n in $freq){if($n){$q=$n/[double]$bytes.Length;$h-=$q*[Math]::Log2($q)}}
    [Math]::Round($h,3)
}
function Kind([byte[]]$bytes){
    if($bytes.Length -ge 4 -and [Text.Encoding]::ASCII.GetString($bytes,0,4) -eq 'GVAS'){return 'GVAS'}
    if($bytes.Length -ge 2){
        if($bytes[0] -eq 31 -and $bytes[1] -eq 139){return 'gzip'}
        if(($bytes[0] -band 15) -eq 8 -and ($bytes[0] -shr 4) -le 7 -and ((256*[int]$bytes[0]+$bytes[1])%31) -eq 0){return 'possible zlib'}
    }
    return 'unknown'
}
$saveReport=@(foreach($name in @('CustomSave.sav','Level.sav','Slot.sav')){
    $file=Join-Path $fixture $name
    if(!(Test-Path -LiteralPath $file -PathType Leaf)){throw "Missing fixture file $name"}
    $size=(Get-Item -LiteralPath $file).Length
    if($size -gt 16777216){throw "Unexpected large save $name"}
    $bytes=[IO.File]::ReadAllBytes($file)
    $kind=Kind $bytes
    $decoded=$null
    if($kind -in 'gzip','possible zlib'){
        $inputStream=[IO.MemoryStream]::new($bytes,$false);$decoder=$null;$sink=[IO.MemoryStream]::new()
        try{
            $decoder=if($kind -eq 'gzip'){[IO.Compression.GZipStream]::new($inputStream,[IO.Compression.CompressionMode]::Decompress)}else{[IO.Compression.ZLibStream]::new($inputStream,[IO.Compression.CompressionMode]::Decompress)}
            $buffer=[byte[]]::new(65536)
            while(($n=$decoder.Read($buffer,0,$buffer.Length)) -gt 0){if($sink.Length+$n -gt 16777216){throw 'Decoded size limit'};$sink.Write($buffer,0,$n)}
            $data=$sink.ToArray()
            $decoded=[ordered]@{success=$true;bytes=$data.Length;kind=(Kind $data);entropy=(Entropy $data)}
        }catch{$decoded=[ordered]@{success=$false;reason=$_.Exception.GetType().Name}}
        finally{if($decoder){$decoder.Dispose()};$inputStream.Dispose();$sink.Dispose()}
    }
    $ascii=[Text.Encoding]::ASCII.GetString($bytes)
    $unicode=[Text.Encoding]::Unicode.GetString($bytes)
    $markers=[ordered]@{}
    foreach($token in @('GVAS','IntProperty','StructProperty','SaveGame','LicenseLevel','LicenceLevel','CustomSave','/Script/GCMC')){
        $markers[$token]=[ordered]@{ascii=$ascii.IndexOf($token,[StringComparison]::Ordinal);utf16=$unicode.IndexOf($token,[StringComparison]::Ordinal)}
    }
    [ordered]@{file=$name;bytes=$size;entropy=(Entropy $bytes);signature=$kind;decoded=$decoded;knownMarkerOffsets=$markers}
})
$saveReport | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $out 'save-format.json')
# Read only documented public IoStore header fields; do not inspect encryption keys or payloads.
$paks=Join-Path $base 'GCMC\Content\Paks'
$tocs=@(foreach($file in Get-ChildItem -LiteralPath $paks -Filter '*.utoc' -File){
    $stream=[IO.File]::OpenRead($file.FullName)
    try{
        $r=[IO.BinaryReader]::new($stream)
        $magic=[Text.Encoding]::ASCII.GetString($r.ReadBytes(16))
        if($magic -ne '-==--==--==--==-'){[ordered]@{name=$file.Name;validMagic=$false};continue}
        $version=$r.ReadByte();[void]$r.ReadBytes(3)
        $headerSize=$r.ReadUInt32();$entryCount=$r.ReadUInt32();$blockCount=$r.ReadUInt32();$blockEntrySize=$r.ReadUInt32();$methodCount=$r.ReadUInt32();$methodNameLength=$r.ReadUInt32();$blockSize=$r.ReadUInt32();$directorySize=$r.ReadUInt32();$partitions=$r.ReadUInt32()
        [ordered]@{name=$file.Name;validMagic=$true;version=$version;headerSize=$headerSize;entryCount=$entryCount;compressedBlocks=$blockCount;blockEntrySize=$blockEntrySize;compressionMethods=$methodCount;compressionMethodNameLength=$methodNameLength;compressionBlockSize=$blockSize;directoryIndexBytes=$directorySize;partitions=$partitions;headerFits=($headerSize -le $file.Length)}
    }finally{$stream.Dispose()}
})
$tocs | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $out 'iostore.json')
Write-Host "Indexed $($index.Count) headers; game module headers $($gameHeaders.Count); matched symbol files $($symbols.Count)"
Write-Host 'Save format and IoStore metadata:'
Get-Content -LiteralPath (Join-Path $out 'save-format.json')
Get-Content -LiteralPath (Join-Path $out 'iostore.json')
Write-Host 'No game files modified; full header index remains local.'
