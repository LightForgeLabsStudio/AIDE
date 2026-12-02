[CmdletBinding(DefaultParameterSetName="Issue")]
param(
    [Parameter(Mandatory,ParameterSetName="Issue")][ValidateRange(1,2147483647)][int]$Issue,
    [Parameter(Mandatory,ParameterSetName="Plan")][string]$Plan,
    [string]$Target = (Get-Location).Path,
    [string]$Godot = $env:GODOT,
    [switch]$CheckOnly
)
$ErrorActionPreference = 'Stop'
$Target = (Resolve-Path -LiteralPath $Target).Path
# The local runtime inherits this process's PATH when it starts.
$toolBin = if ($env:UV_TOOL_BIN_DIR) { $env:UV_TOOL_BIN_DIR } else { "$env:USERPROFILE\.local\bin" }
$env:PATH = "$toolBin;$env:APPDATA\npm;$env:PATH"
# Windows Store aliases can shadow an installed Python in worker shells.
# Resolve and exercise the interpreter, then put its directory first.
$pythonCommand = Get-Command py.exe -ErrorAction SilentlyContinue
if ($pythonCommand) {
    $pythonPath = & $pythonCommand.Source -3 -c 'import sys; print(sys.executable)'
} else {
    $pythonCommand = Get-Command python -ErrorAction SilentlyContinue
    if (!$pythonCommand) { throw 'Missing Python 3 interpreter' }
    $pythonPath = & $pythonCommand.Source -c 'import sys; print(sys.executable)'
}
if ($LASTEXITCODE -or !$pythonPath -or !(Test-Path -LiteralPath $pythonPath -PathType Leaf)) {
    throw 'Python must run successfully; a Windows Store alias is not an interpreter'
}
$env:PATH = "$(Split-Path -Parent $pythonPath);$env:PATH"
& python -c 'import sys; assert sys.version_info.major == 3'
if ($LASTEXITCODE) { throw 'Python 3 preflight failed' }
foreach ($tool in @('git','gh','wo','pwsh')) {
    if (!(Get-Command $tool -ErrorAction SilentlyContinue)) { throw "Missing executable: $tool" }
}
Push-Location $Target
try {
    $repo = & gh repo view --json nameWithOwner --jq .nameWithOwner
    if ($LASTEXITCODE) { throw 'Cannot resolve GitHub repository' }
    $head = & git rev-parse HEAD
    if ($LASTEXITCODE) { throw 'Target must be a Git checkout' }
    foreach ($relative in @('.orchestrator/commands/pr_prepare.yaml','.orchestrator/commands/pr_validate.yaml','.orchestrator/commands/pr_submit_review.yaml','.orchestrator/models/implementer.yaml','.orchestrator/models/reviewer.yaml','.orchestrator/README.md')) {
        $committed = & git rev-parse "HEAD:$relative"
        if ($LASTEXITCODE) { throw "Target HEAD is missing $relative" }
        $local = & git hash-object -- $relative
        if ($LASTEXITCODE -or $committed -ne $local) { throw "Target adapter must match committed HEAD: $relative" }
    }
    & wo workflow validate curated:implement_and_pr_review --runtime local --target $Target
    if ($LASTEXITCODE) { throw 'Installed WO must contain the shared PR workflow and local curated selector support' }
    if ($PSCmdlet.ParameterSetName -eq 'Issue') {
        $issueJson = & gh issue view $Issue --repo $repo --json state,url,title
        if ($LASTEXITCODE) { throw 'Cannot read issue' }
        $ticket = $issueJson | ConvertFrom-Json
        if ($ticket.state -ne 'OPEN') { throw 'Issue must be open' }
        $intakeArguments = @('--input', "ticket=$($ticket.url)")
        $sourceDescription = "Issue: $($ticket.url) - $($ticket.title)"
    } else {
        $planPath = (Resolve-Path -LiteralPath $Plan).Path
        if (!(Test-Path -LiteralPath $planPath -PathType Leaf)) { throw 'Plan must identify a file' }
        $intakeArguments = @('--artifact', "plan=$planPath")
        $sourceDescription = "Plan: $planPath"
    }
    & pwsh -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File tools/gh/submit-review.ps1 -CheckSetup
    if ($LASTEXITCODE) { throw 'Reviewer setup failed' }
    # The curated workflow posts through WO's GitHub connection rather than the project helper.
    $reviewConnection = 'requesting_user'
    $expectedReviewer = 'lightforgelabsdev-review'
    $connectionStatus = & wo github status
    if ($LASTEXITCODE -or ($connectionStatus -join "`n") -notmatch '(?m)^GitHub connected: (?<login>[\w-]+) \(id=\d+\)\s*$') {
        throw 'Cannot verify the GitHub account connected to the local Workflow Orchestrator runtime.'
    }
    $connectedReviewer = $Matches.login
    if ($connectedReviewer -ne $expectedReviewer) {
        throw "Workflow Orchestrator review connection '$reviewConnection' resolves to '$connectedReviewer'; expected '$expectedReviewer'. Use a runtime connected as the dedicated reviewer before submitting."
    }
    Write-Host "Workflow review: $reviewConnection ($connectedReviewer)"
    # Authenticate the project's committed bindings, not an obsolete fixed driver pair.
    $bindingReader = @'
import json, pathlib, yaml
bindings = []
for role in ("implementer", "reviewer"):
    path = pathlib.Path(".orchestrator/models") / (role + ".yaml")
    profiles = yaml.safe_load(path.read_text(encoding="utf-8"))[role]
    if "default" not in profiles:
        raise ValueError(f"Missing default model binding: {role}")
    for tier, binding in profiles.items():
        bindings.append(dict(role=role, tier=tier, driver=binding["driver"],
                             model=binding["model"], effort=binding["effort"]))
print(json.dumps(bindings))
'@
    $bindingJson = & $pythonPath -c $bindingReader
    if ($LASTEXITCODE) { throw 'Cannot read configured workflow model bindings' }
    $checkedBindings = @{}
    foreach ($binding in ($bindingJson | ConvertFrom-Json)) {
        Write-Host "Model $($binding.role)/$($binding.tier): $($binding.driver) $($binding.model) effort=$($binding.effort)"
        $bindingKey = "$($binding.driver):$($binding.model)"
        if ($checkedBindings.ContainsKey($bindingKey)) { continue }
        if (!(Get-Command $binding.driver -ErrorAction SilentlyContinue)) {
            throw "Missing configured driver: $($binding.driver)"
        }
        switch ($binding.driver) {
            'pi' {
                $modelParts = $binding.model -split '/', 2
                if ($modelParts.Count -ne 2) { throw "Pi model must name provider/model: $($binding.model)" }
                $piAuth = & pi auth check --provider $modelParts[0] --model $modelParts[1] --json
                if ($LASTEXITCODE) { throw "Pi authentication check failed for $($binding.model)" }
                if (($piAuth | ConvertFrom-Json).status -ne 'ready') {
                    throw "Pi needs /login $($modelParts[0]) before submission"
                }
            }
            'claude' {
                $claudeAuth = & claude auth status
                if ($LASTEXITCODE -or !($claudeAuth | ConvertFrom-Json).loggedIn) {
                    throw 'Configured Claude driver needs authentication before submission'
                }
            }
            default { throw "Unsupported authentication check for configured driver: $($binding.driver)" }
        }
        $checkedBindings[$bindingKey] = $true
    }
    if ($repo -eq 'LightForgeLabsStudio/the-seeds-we-sow') {
        if (!$Godot -or !(Test-Path -LiteralPath $Godot)) { throw 'Supply -Godot with the Godot 4.6.3 console executable' }
        $version = & $Godot --version
        if ($LASTEXITCODE -or !$version.StartsWith('4.6.3.')) { throw 'Seeds requires Godot 4.6.3; supply -Godot with its console executable' }
        $env:GODOT = $Godot
    }
    Write-Host "Target: $repo at $head"
    Write-Host $sourceDescription
    Write-Host 'Orchestrator creates the job worktree; uncommitted source changes are excluded.'
    if ($CheckOnly) { return }
    & wo submit curated:implement_and_pr_review --runtime local --target $Target --input "review_connection=$reviewConnection" @intakeArguments
    if ($LASTEXITCODE) { throw 'Workflow submission failed; inspect job history before retrying' }
} finally { Pop-Location }
