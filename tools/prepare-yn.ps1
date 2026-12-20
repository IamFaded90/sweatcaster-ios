# Offline asset preparation only. Requires FFmpeg with libvpx-vp9 and libwebp.
# Decoding VP9 with FFmpeg's default vp9 decoder silently drops the alpha plane.
[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$SourceRoot)
$ErrorActionPreference = 'Stop'
$mascot = (Resolve-Path -LiteralPath $SourceRoot).Path
$out = Join-Path (Split-Path -Parent $PSScriptRoot) 'EngineLab/Mascot'
function Find-YNFile([string]$Folder, [string]$Pattern) {
    $files = @(Get-ChildItem -LiteralPath $Folder -Filter $Pattern -File)
    if ($files.Count -ne 1) { throw "Expected one match for $Folder/$Pattern" }
    return $files[0].FullName
}
function Convert-YNStill([string]$InputFile, [string]$Target) {
    & ffmpeg -nostdin -hide_banner -loglevel error -y -i $InputFile -vf 'scale=800:800:flags=lanczos,format=bgra' -frames:v 1 -c:v libwebp -quality 95 -update 1 $Target
    if ($LASTEXITCODE) { throw "Encoding failed: $InputFile" }
}
function Convert-YNMotion([string]$InputFile, [string]$Target, [int]$Side, [int]$Count) {
    # Six frames per sheet. One active sheet per view, at most 5.3 MiB uncompressed.
    $filter = "fps=12,format=rgba,scale=$($Side):$($Side):flags=lanczos,tile=3x2,format=bgra"
    & ffmpeg -nostdin -hide_banner -loglevel error -y -c:v libvpx-vp9 -i $InputFile -vf $filter -frames:v $Count -c:v libwebp -quality 88 -compression_level 3 -start_number 0 "$Target-%d.webp"
    if ($LASTEXITCODE) { throw "Animation encoding failed: $InputFile" }
    for ($i=0; $i -lt $Count; $i++) {
        $path = "$Target-$i.webp"
        $data = & ffprobe -loglevel error -show_entries stream=width,height,pix_fmt -of json $path | ConvertFrom-Json
        $frame = $data.streams[0]
        if ($frame.width -ne 3*$Side -or $frame.height -ne 2*$Side -or $frame.pix_fmt -ne 'yuva420p') {
            throw "Check dimensions and transparency: $path"
        }
    }
}
foreach ($variant in 'youngYN','standard') {
    $folder = Join-Path $out $variant
    New-Item -ItemType Directory -Force -Path $folder | Out-Null
    $standard = $variant -eq 'standard'
    if ($standard) {
        $root = Join-Path $mascot 'standardkarakter-ekstra/standardkarakter-ekstra/gennemsigtig-webm'
        $extra = Join-Path $mascot 'standardkarakter-ekstra/standardkarakter-ekstra/aktiviteter-og-udtryk'
        $side = 320
        $full = Find-YNFile $extra 'reference-full-alpha.webp'
        foreach ($pose in 'idle-hero-pondering','musemoji-confused','activity-sleeping','activity-call','event-birthday','event-new-year','event-valentines-day') {
            Convert-YNStill (Find-YNFile $extra "$pose-alpha.webp") "$folder/$pose.webp"
        }
    } else {
        $sub = '01-young-yn-nu'
        $root = Join-Path $mascot "young-yn-avatar-filer/$sub"
        $side = 480
        $full = Find-YNFile $root 'avatar-*-alpha.webp'
        # "7x12" in the original call files is their aspect ratio, not a grid.
        # Keep a complete over-the-shoulder glance from each supplied MP4.
        $call = Find-YNFile $root '*-call-dark-*.mp4'
        $top = 80
        $key = "crop=448:448:0:$top,format=rgba,colorkey=0x000000:0.018:0.032"
        & ffmpeg -nostdin -loglevel error -y -i $call -vf "fps=12,$key,scale=384:384:flags=lanczos,tile=3x2,format=bgra" -frames:v 8 -c:v libwebp -quality 88 -compression_level 3 -start_number 0 "$folder/waiting-%d.webp"
        if ($LASTEXITCODE) { throw "Call clip failed: $call" }
        & ffmpeg -nostdin -loglevel error -y -ss 1.8 -i $call -vf "$key,scale=800:800:flags=lanczos,format=bgra" -frames:v 1 -c:v libwebp -quality 95 -update 1 "$folder/waiting.webp"
        if ($LASTEXITCODE) { throw "Call poster failed: $call" }
    }
    Convert-YNStill $full "$folder/full.webp"
    $poses = @('idle','waking','working','making_something','milestone_level_up')
    if ($standard) { $poses += @('taking_notes','flip','playing_music') }
    foreach ($pose in $poses) {
        if ($standard) {
            $inputStill = Find-YNFile $root "$($pose)_alpha_still.webp"
            $inputVideo = Find-YNFile $root "$pose.webm"
        } else {
            $inputStill = Find-YNFile (Join-Path $root 'frames') "static-*-$pose.webp"
            $pattern = if ($pose -eq 'idle') { 'avatar-*-?-attempt-*-rgba.webm' } else { "avatar-*-$pose-attempt-*-rgba.webm" }
            $inputVideo = Find-YNFile $root $pattern
        }
        Convert-YNStill $inputStill "$folder/$pose.webp"
        $count = if ($pose -eq 'flip') { 8 } else { 10 }
        Convert-YNMotion $inputVideo "$folder/$pose" $side $count
        Write-Output "$variant / $pose"
    }
}

# The studio offers local video previews on request. Strip the soundtrack
# and source metadata so a preview does not take over a voice conversation.
$dances = Join-Path $mascot 'young-yn-avatar-filer/04-standardkarakter-danse'
$previews = Join-Path $out 'dances'
New-Item -ItemType Directory -Force -Path $previews | Out-Null
foreach ($dance in 'babydoll','cupid','mi_chico','million_dollar_baby','training') {
    $source = Join-Path $dances "JB_$($dance)_916.mp4"
    $target = Join-Path $previews "$dance.mp4"
    & ffmpeg -nostdin -loglevel error -y -i $source -map 0:v:0 -an -map_metadata -1 -vf 'scale=360:640:flags=lanczos,setsar=1' -pix_fmt yuv420p -c:v libx264 -preset medium -crf 23 -movflags +faststart $target
    if ($LASTEXITCODE) { throw "Preview failed: $source" }
    Write-Output "JB / $dance"
}

# Only the supplied stills are used for optional rest outfits.
foreach ($look in 'clown','devil','ghost','grim_reaper','jack_o_lantern','mummy','skeleton','werewolf','witch','zombie') {
    $source = Join-Path $mascot "standardkarakter-ekstra/standardkarakter-ekstra/halloween-looks/$look/preview.webp"
    $target = Join-Path $out "looks/$look"
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    Copy-Item -LiteralPath $source -Destination (Join-Path $target 'full.webp')
}
