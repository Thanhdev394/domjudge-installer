<#
.SYNOPSIS
    Dong goi LCOJ / DOMjudge thanh file tar de mang di thi o phong may
    KHONG CO INTERNET.

.DESCRIPTION
    Script nay:

      1. Kiem tra 3 image can thiet (keo ve neu may con mang):
             mariadb:10.11
             domjudge/domserver:latest
             domjudge/judgehost:latest
      2. `docker save` ca 3 image vao MOT file: lcoj-domjudge-offline.tar
      3. Chep kem tai lieu huong dan + config vao thu muc lcoj-offline-package/
         (khong chep custom-ui: ban commit giao dien qua Git hoac tu chep tay).

    Bo file tao ra co the chep bang USB ra phong may, roi chay script
    import-offline.ps1 (nam trong goi) de `docker load` va khoi dong.

.PARAMETER OutputDir
    Thu muc ket qua. Mac dinh: <repo>\lcoj-offline-package

.PARAMETER OutputFile
    Ten file image. Mac dinh: lcoj-domjudge-offline.tar

.PARAMETER IncludeUi
    Chep kem ca ./custom-ui (giao dien LCOJ da tuy bien) vao goi - huu ich khi
    phong may khong lay duoc code tu Git.

.PARAMETER SkipPull
    Khong goi `docker pull` (dung khi may da offline va image da co san).

.PARAMETER Compress
    Nen them bang gzip (lcoj-domjudge-offline.tar.gz) de giam dung luong khi
    chep USB. Doi lai phai giai nen tren may dich (script import tu xu ly).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\export-offline.ps1 -IncludeUi

.EXAMPLE
    .\export-offline.ps1 -Compress -IncludeUi
#>

[CmdletBinding()]
param(
    [string] $OutputDir  = '',
    [string] $OutputFile = 'lcoj-domjudge-offline.tar',
    [switch] $IncludeUi,
    [switch] $SkipPull,
    [switch] $Compress
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Root      = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    $OutputDir = Join-Path $Root 'lcoj-offline-package'
}

$Images = @(
    'mariadb:10.11',
    'domjudge/domserver:latest',
    'domjudge/judgehost:latest'
)

function Write-Step { param([string] $m) Write-Host ""; Write-Host "=== $m ===" -ForegroundColor Cyan }
function Write-Ok   { param([string] $m) Write-Host "[ok]   $m" -ForegroundColor Green }
function Write-Info { param([string] $m) Write-Host "[..]   $m" }
function Write-Warn { param([string] $m) Write-Host "[!]    $m" -ForegroundColor Yellow }
function Write-Err  { param([string] $m) Write-Host "[loi]  $m" -ForegroundColor Red }

function Get-SizeMb {
    param([string] $Path)
    if (-not (Test-Path -LiteralPath $Path)) { return 0 }
    return [math]::Round(((Get-Item -LiteralPath $Path).Length / 1MB), 1)
}

Write-Host ''
Write-Host '############################################################' -ForegroundColor Cyan
Write-Host '#   LCOJ - Dong goi offline (docker save)                   #' -ForegroundColor Cyan
Write-Host '############################################################' -ForegroundColor Cyan
Write-Host ''

# ---------------------------------------------------------------------------
#  Kiem tra Docker
# ---------------------------------------------------------------------------
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Err 'Khong tim thay lenh "docker". Hay cai va mo Docker Desktop truoc.'
    exit 1
}
$null = & docker info --format '{{.ServerVersion}}' 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Err 'Docker Desktop chua chay (khong ket noi duoc Docker engine).'
    Write-Host '  -> Mo Docker Desktop, doi den khi bao "Engine running" roi thu lai.'
    exit 1
}
Write-Ok 'Docker da san sang'

# ---------------------------------------------------------------------------
#  Kiem tra / keo image
# ---------------------------------------------------------------------------
Write-Step 'Kiem tra image'
foreach ($img in $Images) {
    $null = & docker image inspect $img 2>$null
    $exists = ($LASTEXITCODE -eq 0)

    if (-not $exists) {
        if ($SkipPull) {
            Write-Err "Thieu image $img va ban da chon -SkipPull."
            Write-Host "  Chay: docker pull $img"
            exit 1
        }
        Write-Info "Chua co $img - dang keo ve (can Internet)..."
        & docker pull $img
        if ($LASTEXITCODE -ne 0) {
            Write-Err "Khong keo duoc $img."
            Write-Host '  -> Kiem tra mang, hoac chay lai voi may da co image san.'
            exit 1
        }
    }

    $sizeRaw = @(& docker image inspect $img --format '{{.Size}}' 2>$null | Select-Object -First 1)
    if ($sizeRaw -and "$sizeRaw" -match '^\d+$') {
        $sizeMb = [math]::Round(([double]$sizeRaw / 1MB), 1)
        Write-Ok "$img ($sizeMb MB)"
    } else {
        Write-Ok $img
    }
}

# Canh bao neu domserver va judgehost khac phien ban
$djVer = (@(& docker image inspect 'domjudge/domserver:latest' --format '{{index .Config.Labels "org.opencontainers.image.version"}}' 2>$null) -join '').Trim()
$jhVer = (@(& docker image inspect 'domjudge/judgehost:latest' --format '{{index .Config.Labels "org.opencontainers.image.version"}}' 2>$null) -join '').Trim()
if ($djVer -and $jhVer -and $djVer -ne $jhVer) {
    Write-Warn "domserver ($djVer) va judgehost ($jhVer) KHAC phien ban - co the khong tuong thich."
}

# ---------------------------------------------------------------------------
#  Chuan bi thu muc
# ---------------------------------------------------------------------------
Write-Step 'Chuan bi thu muc dong goi'
if (Test-Path -LiteralPath $OutputDir) {
    Write-Warn "Thu muc $OutputDir da ton tai - se ghi de cac file cung ten."
} else {
    New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
}
Write-Ok $OutputDir

$tarPath = Join-Path $OutputDir $OutputFile

# ---------------------------------------------------------------------------
#  docker save
# ---------------------------------------------------------------------------
Write-Step 'Dang xuat image (co the mat 5-20 phut tuy o dia)'
Write-Info "File dich: $tarPath"
Write-Info 'Dung luong uoc tinh: 1.5 - 2.5 GB'

# docker save ghi canh bao ra stderr; khong de PowerShell coi do la loi.
$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    & docker save -o $tarPath @Images
    $saveCode = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $prev
}

if ($saveCode -ne 0) {
    Write-Err "docker save that bai (exit $saveCode)."
    exit 1
}

$tarMb = Get-SizeMb $tarPath
Write-Ok "Da tao $OutputFile ($tarMb MB)"

# Nen gzip neu duoc chon
$finalImageFile = $OutputFile
if ($Compress) {
    Write-Step 'Dang nen bang gzip...'
    $gzPath = "$tarPath.gz"
    $in  = [System.IO.File]::OpenRead($tarPath)
    try {
        $out = [System.IO.File]::Create($gzPath)
        try {
            $gzip = [System.IO.Compression.GZipStream]::new($out, [System.IO.Compression.CompressionLevel]::Optimal)
            try { $in.CopyTo($gzip) } finally { $gzip.Dispose() }
        } finally { $out.Dispose() }
    } finally { $in.Dispose() }

    Remove-Item -LiteralPath $tarPath -Force
    $finalImageFile = "$OutputFile.gz"
    Write-Ok "Da nen: $(Get-SizeMb $gzPath) MB"
}

# ---------------------------------------------------------------------------
#  Chep config + tai lieu
# ---------------------------------------------------------------------------
Write-Step 'Chep config va huong dan'
foreach ($f in @('docker-compose.yml', 'docker-compose.init.yml', 'setup.ps1', 'README-OFFLINE.md')) {
    $src = Join-Path $Root $f
    if (Test-Path -LiteralPath $src) {
        Copy-Item -LiteralPath $src -Destination $OutputDir -Force
        Write-Ok $f
    } else {
        Write-Warn "Khong tim thay $f"
    }
}

if ($IncludeUi) {
    $uiSrc = Join-Path $Root 'custom-ui'
    $uiDst = Join-Path $OutputDir 'custom-ui'
    if (Test-Path -LiteralPath $uiSrc) {
        Write-Info 'Chep custom-ui/ (giao dien LCOJ)...'
        if (Test-Path -LiteralPath $uiDst) { Remove-Item -LiteralPath $uiDst -Recurse -Force }
        # Chi chep templates + public, bo qua cac thu muc temp cua setup.
        New-Item -ItemType Directory -Path $uiDst -Force | Out-Null
        foreach ($sub in @('templates', 'public')) {
            $s = Join-Path $uiSrc $sub
            if (Test-Path -LiteralPath $s) {
                Copy-Item -LiteralPath $s -Destination $uiDst -Recurse -Force
            }
        }
        $uiCount = @(Get-ChildItem -LiteralPath $uiDst -Recurse -File -Force).Count
        Write-Ok "custom-ui ($uiCount file)"
    } else {
        Write-Warn 'Khong tim thay custom-ui/'
    }
}

# Sinh script import + huong dan ngay trong goi
$importSrc = Join-Path $Root 'import-offline.ps1'
if (Test-Path -LiteralPath $importSrc) {
    Copy-Item -LiteralPath $importSrc -Destination $OutputDir -Force
    Write-Ok 'import-offline.ps1'
}

# ---------------------------------------------------------------------------
#  Tom tat
# ---------------------------------------------------------------------------
Write-Step 'HOAN TAT'
Write-Host "   Thu muc goi   : $OutputDir"
Write-Host "   File image    : $finalImageFile ($(Get-SizeMb (Join-Path $OutputDir $finalImageFile)) MB)"
Write-Host ''
Write-Host '   Chep ca thu muc tren ra USB, mang sang phong may thi offline.'
Write-Host '   Tai phong may, mo PowerShell tai thu muc do va chay:'
Write-Host '       powershell -ExecutionPolicy Bypass -File .\import-offline.ps1'
Write-Host ''
