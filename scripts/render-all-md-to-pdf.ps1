[CmdletBinding()]
param(
  # Folder to scan recursively for .md files
  [Parameter()]
  [string]$RootPath = (Get-Location).Path,

  # If true, skips rendering when the output PDF exists and is newer than the source MD
  [Parameter()]
  [bool]$SkipIfPdfNewer = $true,

  # If set, continues rendering remaining files even if one fails (default: continue)
  [Parameter()]
  [switch]$StopOnError
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-QuartoExe {
  $cmd = Get-Command quarto -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }

  $programFiles = $env:ProgramFiles
  $programFilesX86 = [Environment]::GetFolderPath('ProgramFilesX86')
  $localPrograms = if ($env:LocalAppData) { Join-Path $env:LocalAppData 'Programs' } else { $null }

  $candidates = @()
  if ($programFiles) {
    $candidates += (Join-Path $programFiles 'Quarto\bin\quarto.exe')
  }
  if ($programFilesX86) {
    $candidates += (Join-Path $programFilesX86 'Quarto\bin\quarto.exe')
  }
  if ($localPrograms) {
    $candidates += (Join-Path $localPrograms 'Quarto\bin\quarto.exe')
  }

  foreach ($candidate in $candidates) {
    if ($candidate -and (Test-Path -LiteralPath $candidate)) {
      return $candidate
    }
  }

  throw @(
    'Quarto was not found.'
    'Install it first, then re-run:'
    '  winget install -e --id Posit.Quarto --accept-package-agreements --accept-source-agreements'
    'Or download from https://quarto.org/docs/get-started/'
  ) -join [Environment]::NewLine
}

function Ensure-PdfEngine {
  param(
    [Parameter(Mandatory = $true)]
    [string]$QuartoExe
  )

  # Quarto uses a LaTeX engine like lualatex for PDF output.
  $latex = Get-Command lualatex -ErrorAction SilentlyContinue
  if ($latex) { return }

  Write-Host 'LaTeX engine (lualatex) not found; installing TinyTeX via Quarto...'
  try {
    & $QuartoExe install tinytex --no-prompt
  } catch {
    Write-Host 'TinyTeX install failed. You can try manually:'
    Write-Host '  quarto install tinytex'
    throw
  }
}

$root = Resolve-Path -LiteralPath $RootPath
$quartoExe = Get-QuartoExe

Write-Host "Using Quarto: $quartoExe"
& $quartoExe --version

Ensure-PdfEngine -QuartoExe $quartoExe

$mdFiles = Get-ChildItem -LiteralPath $root.Path -Recurse -File -Filter '*.md' |
  Where-Object {
    $_.FullName -notmatch '\\(?:\.venv|\.git)\\'
  } |
  Sort-Object FullName

if (-not $mdFiles -or $mdFiles.Count -eq 0) {
  Write-Host "No .md files found under: $($root.Path)"
  exit 0
}

$failures = New-Object System.Collections.Generic.List[string]
$rendered = 0
$skipped = 0

foreach ($file in $mdFiles) {
  $pdfPath = [System.IO.Path]::ChangeExtension($file.FullName, '.pdf')

  if ($SkipIfPdfNewer -and (Test-Path -LiteralPath $pdfPath)) {
    $pdfItem = Get-Item -LiteralPath $pdfPath
    if ($pdfItem.LastWriteTimeUtc -ge $file.LastWriteTimeUtc) {
      Write-Host "SKIP (PDF newer): $($file.FullName)"
      $skipped++
      continue
    }
  }

  Write-Host "RENDER: $($file.FullName)"

  try {
    $priorPdfUtc = if (Test-Path -LiteralPath $pdfPath) {
      (Get-Item -LiteralPath $pdfPath).LastWriteTimeUtc
    } else {
      [DateTime]::MinValue
    }

    # Quarto refuses to render .md files that include executable/diagram blocks (e.g., Mermaid).
    # Workaround: render a temporary .qmd copy but output the PDF next to the original .md.
    # Also: preprocess the markdown to ensure there's a blank line before table headers
    # so Quarto renders tables correctly when the source lacks a preceding blank line.
    $tempQmdName = $file.BaseName + '.__render__.qmd'
    $tempQmd = Join-Path $file.DirectoryName $tempQmdName
    try {
      # Read original file as lines
      $lines = Get-Content -LiteralPath $file.FullName -Encoding UTF8 -ErrorAction Stop

      # Build output with inserted blank line before table header/separator blocks when needed
      $out = New-Object System.Collections.Generic.List[string]
      for ($i = 0; $i -lt $lines.Length; $i++) {
        if ($i -lt ($lines.Length - 1)) {
          $h = $lines[$i]
          $s = $lines[$i + 1]
          # Header line contains at least one pipe, separator is a line of pipes/dashes/colons/spaces
          # Accept headers that don't start with a leading pipe and Unicode dashes (–, —)
          if ($h -match '^[ \t]*.*\|.*$' -and $s -match '^[ \t]*\|?[\s\|:\-–—]+$') {
            if ($out.Count -eq 0 -or $out[$out.Count - 1].Trim() -ne '') {
              $out.Add('') | Out-Null
            }
          }
        }
        $out.Add($lines[$i]) | Out-Null
      }

      # Write preprocessed content to temp qmd file
      ($out -join [Environment]::NewLine) | Set-Content -LiteralPath $tempQmd -Encoding UTF8

      $outputFileName = [System.IO.Path]::GetFileName($pdfPath)
      Push-Location -LiteralPath $file.DirectoryName
      try {
        # NOTE: Quarto's --output flag expects a file name (not a path) and writes relative to CWD.
        & $quartoExe render $tempQmdName --to pdf --output $outputFileName | Out-Host
      } finally {
        Pop-Location
      }

      if ($LASTEXITCODE -ne 0) {
        throw "Quarto render failed with exit code $LASTEXITCODE"
      }
    } finally {
      if (Test-Path -LiteralPath $tempQmd) {
        Remove-Item -LiteralPath $tempQmd -Force
      }
    }

    if (-not (Test-Path -LiteralPath $pdfPath)) {
      throw "Render completed but PDF not found at expected path: $pdfPath"
    }

    $newPdfUtc = (Get-Item -LiteralPath $pdfPath).LastWriteTimeUtc
    if ($newPdfUtc -le $priorPdfUtc) {
      throw "Render did not update PDF timestamp (possible render failure): $pdfPath"
    }

    $rendered++
  } catch {
    $msg = "FAILED: $($file.FullName) :: $($_.Exception.Message)"
    Write-Host $msg
    $failures.Add($msg) | Out-Null

    if ($StopOnError) {
      throw
    }
  }
}

Write-Host ''
Write-Host "Done. Rendered: $rendered; Skipped: $skipped; Failed: $($failures.Count)"

if ($failures.Count -gt 0) {
  Write-Host ''
  Write-Host 'Failures:'
  $failures | ForEach-Object { Write-Host "- $_" }
  exit 1
}
