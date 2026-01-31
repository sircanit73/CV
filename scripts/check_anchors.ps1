$docs = Get-ChildItem -Path docs -Filter *.md
$anchors = @{}
foreach ($f in $docs) {
    $text = Get-Content $f.FullName -Raw -ErrorAction Stop
    $matches = [regex]::Matches($text, '\{#([^}]+)\}')
    foreach ($m in $matches) {
        $anchors[$m.Groups[1].Value] = $true
    }
}

$missing = @()
$missingExternal = @()
foreach ($f in $docs) {
    $text = Get-Content $f.FullName -Raw -ErrorAction Stop
    $matches = [regex]::Matches($text, '\]\(#([^\)]+)\)')
    foreach ($m in $matches) {
        $a = $m.Groups[1].Value
        if (-not $anchors.ContainsKey($a)) {
            $missing += "{0}: #{1}" -f $f.Name, $a
        }
    }
    $matches2 = [regex]::Matches($text, '\]\(([^\)]+)\)')
    foreach ($m in $matches2) {
        $link = $m.Groups[1].Value
        if ($link -match '#') {
            $parts = $link -split '#'
            $path = $parts[0]
            $anchor = $parts[1]
            if ([string]::IsNullOrEmpty($path)) { continue }
            $target = Join-Path -Path 'docs' -ChildPath $path
            if (-not (Test-Path $target)) {
                $missingExternal += "{0}: {1} (file missing)" -f $f.Name, $link
            } else {
                $ttext = Get-Content $target -Raw -ErrorAction Stop
                if (-not ($ttext -match "\{#${anchor}\}")) {
                    $missingExternal += "{0}: {1} (anchor missing)" -f $f.Name, $link
                }
            }
        }
    }
}

Write-Output "Checked $($docs.Count) markdown files."
if ($missing.Count -eq 0 -and $missingExternal.Count -eq 0) {
    Write-Output "No missing intra-doc anchors found."
} else {
    if ($missing.Count -gt 0) {
        Write-Output "`nMissing intra-doc anchors (link source file, anchor):"
        $missing | ForEach-Object { Write-Output "- $_" }
    }
    if ($missingExternal.Count -gt 0) {
        Write-Output "`nMissing file/anchor links:"
        $missingExternal | ForEach-Object { Write-Output "- $_" }
    }
}
