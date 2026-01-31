[CmdletBinding()]
param(
  # Folder containing the .md files to combine (non-recursive)
  [Parameter()]
  [string]$DocsPath = (Get-Location).Path,

  # Output PDF filename (written into DocsPath)
  [Parameter()]
  [string]$OutputFileName = 'combined.pdf',

  # Keep the generated combined .qmd on disk (useful for debugging TeX/layout issues)
  [Parameter()]
  [switch]$KeepIntermediates
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Normalize-MarkdownForLists {
  <#
    Ensures there is a blank line before a list block starts.
    This makes list parsing more reliable in Pandoc/Quarto, especially
    when a list follows a paragraph ending with ':' or similar.

    - Only applies outside fenced code blocks (``` / ~~~).
    - Does not add blank lines between adjacent list items.
  #>
  param(
    [Parameter(Mandatory = $true)]
    [string]$Content
  )

  $listRe = [regex]'^(\s*)(?:[-*+]|\d+\.)\s+'
  $fenceRe = [regex]'^(\s*)(```|~~~)'

  # NOTE: PowerShell's `-split` uses regex; passing extra args like 'SimpleMatch'
  # changes behavior and can prevent splitting. Keep this simple and reliable.
  $lines = $Content -split "\r?\n"
  $out = New-Object System.Collections.Generic.List[string]
  $inFence = $false

  foreach ($line in $lines) {
    if ($fenceRe.IsMatch($line)) {
      $inFence = -not $inFence
      $out.Add($line) | Out-Null
      continue
    }

    if (-not $inFence -and $listRe.IsMatch($line)) {
      if ($out.Count -gt 0) {
        $prev = $out[$out.Count - 1]
        $prevIsBlank = ($prev.Trim() -eq '')
        $prevIsList = $listRe.IsMatch($prev)
        if (-not $prevIsBlank -and -not $prevIsList) {
          $out.Add('') | Out-Null
        }
      }
    }

    $out.Add($line) | Out-Null
  }

  return ($out -join "`n")
}

function Normalize-MarkdownForTables {
  <#
    Ensures there is a blank line before a Markdown table header when the
    following line is a separator (e.g. `|---|---:|` or `---|---:`).

    - Only applies outside fenced code blocks (``` / ~~~).
    - Accepts headers that do not start with a leading `|` and Unicode dashes.
  #>
  param(
    [Parameter(Mandatory = $true)]
    [string]$Content
  )

  $fenceRe = [regex]'^(	|\s*)(```|~~~)'

  $lines = $Content -split "\r?\n"
  $out = New-Object System.Collections.Generic.List[string]
  $inFence = $false

  for ($i = 0; $i -lt $lines.Length; $i++) {
    $line = $lines[$i]

    if ($fenceRe.IsMatch($line)) {
      $inFence = -not $inFence
      $out.Add($line) | Out-Null
      continue
    }

    if (-not $inFence -and $i -lt ($lines.Length - 1)) {
      $h = $line
      $s = $lines[$i + 1]
      # Header: any line containing '|' (allows no leading pipe)
      # Separator: optional leading '|' and a sequence of pipes/spaces/colons/dashes (accept en/em dashes)
      if ($h -match '^[ \t]*.*\|.*$' -and $s -match '^[ \t]*\|?[\s\|:\-–—]+$') {
        if ($out.Count -eq 0 -or $out[$out.Count - 1].Trim() -ne '') {
          $out.Add('') | Out-Null
        }
      }
    }

    $out.Add($line) | Out-Null
  }

  return ($out -join "`n")
}

function Get-QuartoExe {
  $cmd = Get-Command quarto -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }

  $programFiles = $env:ProgramFiles
  $programFilesX86 = [Environment]::GetFolderPath('ProgramFilesX86')
  $localPrograms = if ($env:LocalAppData) { Join-Path $env:LocalAppData 'Programs' } else { $null }

  $candidates = @()
  if ($programFiles) { $candidates += (Join-Path $programFiles 'Quarto\bin\quarto.exe') }
  if ($programFilesX86) { $candidates += (Join-Path $programFilesX86 'Quarto\bin\quarto.exe') }
  if ($localPrograms) { $candidates += (Join-Path $localPrograms 'Quarto\bin\quarto.exe') }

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

  $latex = Get-Command lualatex -ErrorAction SilentlyContinue
  if ($latex) { return }

  Write-Host 'LaTeX engine (lualatex) not found; installing TinyTeX via Quarto...'
  & $QuartoExe install tinytex --no-prompt | Out-Host
}

$docs = Resolve-Path -LiteralPath $DocsPath
$quartoExe = Get-QuartoExe

Write-Host "Using Quarto: $quartoExe"
& $quartoExe --version

Ensure-PdfEngine -QuartoExe $quartoExe

# Pick up "chapter" files by default: 00-*.md, 01-*.md, etc.
# Exclude helper files like README.md or -TableOfContents.md.
$mdFiles = Get-ChildItem -LiteralPath $docs.Path -File -Filter '*.md' |
  Where-Object {
    $_.Name -match '^[0-9]{2}-.*\.md$'
  } |
  Sort-Object Name

if (-not $mdFiles -or $mdFiles.Count -eq 0) {
  throw "No numbered .md files found in: $($docs.Path)"
}

# Build a temporary combined .qmd that includes all the .md files.
# We render from within DocsPath so relative include paths work.
$tempQmdName = '__combined.__render__.qmd'
$tempQmdPath = Join-Path $docs.Path $tempQmdName

try {
  $lines = New-Object System.Collections.Generic.List[string]
  $lines.Add('---') | Out-Null
  $lines.Add('format:') | Out-Null
  $lines.Add('  pdf:') | Out-Null
  $lines.Add('    keep-tex: true') | Out-Null
  # Asegurar que el archivo _pdf-header.tex se incluya correctamente
  $lines.Add('header-includes:') | Out-Null
  $lines.Add('  - \input{docs/_pdf-header.tex}') | Out-Null
  $lines.Add('---') | Out-Null
  $lines.Add('') | Out-Null

  # Ajustar configuraciones globales de LaTeX para reflejar los cambios en márgenes y diseño
  $lines.Add('```{=latex}') | Out-Null
  $lines.Add('\setlength{\parindent}{0pt}') | Out-Null
  $lines.Add('\setlength{\parskip}{0.5em}') | Out-Null
  $lines.Add('\renewcommand{\normalsize}{\fontsize{10}{12}\selectfont}') | Out-Null
  $lines.Add('\setlength{\itemsep}{0pt}') | Out-Null
  $lines.Add('\setlength{\parsep}{0pt}') | Out-Null
  $lines.Add('```') | Out-Null
  $lines.Add('') | Out-Null

  foreach ($file in $mdFiles) {
    $raw = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
    $normalized = Normalize-MarkdownForLists -Content $raw
    $normalized = Normalize-MarkdownForTables -Content $normalized
    $lines.Add($normalized) | Out-Null
    $lines.Add('') | Out-Null
  }

  Set-Content -LiteralPath $tempQmdPath -Value $lines -Encoding UTF8

  Push-Location -LiteralPath $docs.Path
  try {
    if (Test-Path -LiteralPath $OutputFileName) {
      Remove-Item -LiteralPath $OutputFileName -Force
    }

    Write-Host "RENDER SINGLE PDF: $($docs.Path)\\$OutputFileName"
    & $quartoExe render $tempQmdName --to pdf --output $OutputFileName | Out-Host

    if ($LASTEXITCODE -ne 0) {
      throw "Quarto render failed with exit code $LASTEXITCODE"
    }

    if (-not (Test-Path -LiteralPath $OutputFileName)) {
      throw "Render completed but PDF not found: $($docs.Path)\\$OutputFileName"
    }
  } finally {
    Pop-Location
  }
} finally {
  if (-not $KeepIntermediates) {
    if (Test-Path -LiteralPath $tempQmdPath) {
      Remove-Item -LiteralPath $tempQmdPath -Force
    }
  }
}

Write-Host 'Done.'
