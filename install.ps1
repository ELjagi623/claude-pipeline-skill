# Installs the /pipeline skill (with its three role definitions) into ~/.claude (user level).
# The roles live inside the skill folder, so nothing is registered as a global sub-agent:
# without typing /pipeline, no pipeline agent can be picked automatically.
#
# From a local checkout or unzipped release:
#   powershell -ExecutionPolicy Bypass -File .\install.ps1
# Standalone (downloads the files from GitHub):
#   irm https://raw.githubusercontent.com/ELjagi623/claude-pipeline-skill/main/install.ps1 | iex
#
# Optional environment variables:
#   PIPELINE_LANG      prompt language: zh (Chinese, default) or en (English)
#   PIPELINE_REF       branch or tag to download in standalone mode (default: main)
#   CLAUDE_CONFIG_DIR  Claude Code config directory (default: ~/.claude)

& {
    param([string]$ScriptPath)
    $ErrorActionPreference = 'Stop'

    $Repo = 'ELjagi623/claude-pipeline-skill'
    $Lang = if ($env:PIPELINE_LANG) { $env:PIPELINE_LANG.ToLowerInvariant() } else { 'zh' }
    if (@('zh', 'en') -notcontains $Lang) { throw "PIPELINE_LANG must be 'zh' or 'en' (got '$Lang')." }
    # The English files live under en/ in the repo; both languages install to the same place.
    $Prefix = if ($Lang -eq 'en') { 'en/' } else { '' }
    $Ref = if ($env:PIPELINE_REF) { $env:PIPELINE_REF } else { 'main' }
    $ClaudeDir = if ($env:CLAUDE_CONFIG_DIR) { $env:CLAUDE_CONFIG_DIR } else { Join-Path $HOME '.claude' }
    $Files = @(
        'skills/pipeline/SKILL.md',
        'skills/pipeline/roles/planner.md',
        'skills/pipeline/roles/developer.md',
        'skills/pipeline/roles/tester.md'
    )
    # Registered as global sub-agents by versions before 1.3.1; moved aside so they cannot be auto-selected.
    $Legacy = @(
        'agents/pipeline-planner.md',
        'agents/pipeline-developer.md',
        'agents/pipeline-tester.md'
    )

    $Src = $null
    if ($ScriptPath) {
        $dir = Split-Path -Parent $ScriptPath
        if (Test-Path (Join-Path $dir ($Prefix + 'skills/pipeline/SKILL.md'))) { $Src = $dir }
    }

    $Tmp = $null
    try {
        if (-not $Src) {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            $Tmp = Join-Path ([IO.Path]::GetTempPath()) ('claude-pipeline-' + [guid]::NewGuid().ToString('N'))
            Write-Host "Downloading $Repo@$Ref ($Lang) ..."
            foreach ($f in $Files) {
                $out = Join-Path $Tmp ($Prefix + $f)
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $out) | Out-Null
                Invoke-WebRequest -UseBasicParsing -Uri "https://raw.githubusercontent.com/$Repo/$Ref/$Prefix$f" -OutFile $out
            }
            $Src = $Tmp
        }

        $stamp = Get-Date -Format 'yyyyMMddHHmmss'
        foreach ($f in $Files) {
            $to = Join-Path $ClaudeDir $f
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $to) | Out-Null
            if (Test-Path $to) {
                Copy-Item $to "$to.bak.$stamp"
                Write-Host "Backed up existing $to"
            }
            Copy-Item (Join-Path $Src ($Prefix + $f)) $to -Force
            Write-Host "Installed $to"
        }
        foreach ($f in $Legacy) {
            $old = Join-Path $ClaudeDir $f
            if (Test-Path $old) {
                Move-Item $old "$old.bak.$stamp" -Force
                Write-Host "Moved legacy global agent aside: $old -> $old.bak.$stamp"
            }
        }
        Write-Host ''
        Write-Host "Done ($Lang). Open a NEW Claude Code session, then type: /pipeline <your full requirements>"
    }
    finally {
        if ($Tmp -and (Test-Path $Tmp)) { Remove-Item -Recurse -Force $Tmp }
    }
} $PSCommandPath
