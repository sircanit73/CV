$docs = Get-ChildItem -Path docs -Filter *.md
$errors = @()
foreach ($f in $docs) {
    $lines = Get-Content $f.FullName
    $inCode = $false
    $i = 0
    while ($i -lt $lines.Count) {
        $line = $lines[$i]
        if ($line -match '^```') { $inCode = -not $inCode; $i++; continue }
        if (-not $inCode -and $line -match '\|') {
            # collect contiguous pipe block
            $start = $i
            $block = @()
            while ($i -lt $lines.Count -and ($lines[$i] -match '\|' -or $lines[$i] -match '^\s*$')) {
                $block += $lines[$i]
                $i++
            }
            # process block to find header separator (line with --- and |)
            $sepIndex = -1
            for ($j=0; $j -lt $block.Count; $j++) {
                if ($block[$j] -match '---') { $sepIndex = $j; break }
            }
            if ($sepIndex -ge 1) {
                $header = $block[$sepIndex-1]
                $sep = $block[$sepIndex]
                # count columns by splitting header by | and removing empty edges
                $colsHeader = ($header -split '\|').Count
                $colsSep = ($sep -split '\|').Count
                # count data rows columns and check consistency
                $dataIssues = @()
                for ($k = $sepIndex+1; $k -lt $block.Count; $k++) {
                    $row = $block[$k]
                    if ($row -match '^\s*$') { continue }
                    $colsRow = ($row -split '\|').Count
                    if ($colsRow -ne $colsHeader) { $dataIssues += @{line = $start + $k + 1; cols = $colsRow}
                    }
                }
                if ($colsHeader -ne $colsSep -or $dataIssues.Count -gt 0) {
                    $errors += @{file=$f.Name; startLine=$start+1; headerCols=$colsHeader; sepCols=$colsSep; dataIssues=$dataIssues}
                }
            }
        } else { $i++ }
    }
}

if ($errors.Count -eq 0) {
    Write-Output "No table structure issues found in docs/*.md"
} else {
    Write-Output "Table structure issues found:";
    foreach ($e in $errors) {
        Write-Output "- $($e.file): block starting line $($e.startLine): headerCols=$($e.headerCols), sepCols=$($e.sepCols)"
        if ($e.dataIssues.Count -gt 0) {
            foreach ($d in $e.dataIssues) { Write-Output "  - data row line $($d.line) has $($d.cols) columns" }
        }
    }
}
