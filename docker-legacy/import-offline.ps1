<#
.SYNOPSIS
    Khoi phuc va chay LCOJ / DOMjudge tren may KHONG CO INTERNET
    (ban duoc tao ra boi export-offline.ps1).

.DESCRIPTION
    Script nay:

      1. `docker load` cac image tu file lcoj-domjudge-offline.tar(.gz)
      2. Kiem tra giao dien trong ./custom-ui (bat buoc phai co noi dung)
      3. `docker compose up -d` voi docker-compose.yml
      4. In dia chi web va mat khau admin

    Khong buoc nao can Internet. Neu ban chua co giao dien (khong dung
    -IncludeUi khi dong goi), hay chep thu muc custom-ui tu Git vao day truoc.

.PARAMETER ImageFile
    Duong dan file image. Mac dinh: tu tim lcoj-domjudge-offline.tar hoac .tar.gz
    trong thu muc hien tai.

.PARAMETER Fresh
    Xoa du lieu cu (database, mat khau admin) truoc khi chay lai tu dau.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\import-offline.ps1
#>

[CmdletBinding()]
param(
    [string] $ImageFile = '',
    [switch] $Fresh
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$Root = $PSScriptRoot

function Write-Step { param([string] $m) Write-Host ""; Write-Host "=== $m ===" -ForegroundColor Cyan }
function Write-Ok   { param([string] $m) Write-Host "[ok]   $m" -ForegroundColor Green }
function Write-Info { param([string] $m) Write-Host "[..]   $m" }
function Write-Warn { param([string] $m) Write-Host "[!]    $m" -ForegroundColor Yellow }
function Write-Err  { param([string] $m) Write-Host "[loi]  $m" -ForegroundColor Red }

Write-Host ''
Write-Host '############################################################' -ForegroundColor Cyan
Write-Host '#   LCOJ - Khoi phuc tu goi offline                         #' -ForegroundColor Cyan
Write-Host '############################################################' -ForegroundColor Cyan
Write-Host ''

# ---------------------------------------------------------------------------
#  Docker
# ---------------------------------------------------------------------------
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Err 'Khong tim thay lenh "docker". Hay cai va mo Docker Desktop truoc.'
    exit 1
}
$null = & docker info --format '{{.ServerVersion}}' 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Err 'Docker Desktop chua chay. Mo Docker Desktop roi thu lai.'
    exit 1
}
Write-Ok 'Docker da san sang'

# ---------------------------------------------------------------------------
#  Tim file image
# ---------------------------------------------------------------------------
Write-Step 'Tim file image'
if ([string]::IsNullOrWhiteSpace($ImageFile)) {
    $candidates = @(
        (Join-Path $Root 'lcoj-domjudge-offline.tar'),
        (Join-Path $Root 'lcoj-domjudge-offline.tar.gz')
    )
    $ImageFile = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $ImageFile) {
        Write-Err 'Khong tim thay lcoj-domjudge-offline.tar(.gz) trong thu muc.'
        Write-Host '  -> Chay lai voi duong dan cu the:'
        Write-Host '       .\import-offline.ps1 -ImageFile D:\usb\lcoj-domjudge-offline.tar'
        exit 1
    }
}
if (-not (Test-Path -LiteralPath $ImageFile)) {
    Write-Err "Khong tim thay file: $ImageFile"
    exit 1
}
$sizeMb = [math]::Round(((Get-Item -LiteralPath $ImageFile).Length / 1MB), 1)
Write-Ok "$ImageFile ($sizeMb MB)"

# ---------------------------------------------------------------------------
#  docker load
# ---------------------------------------------------------------------------
Write-Step 'Dang nap image (co the mat 5-20 phut)'

$prev = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    if ($ImageFile -like '*.gz') {
        # docker load khong tu giai nen .gz => giai nen ra file tam roi load.
        $tmpTar = Join-Path $env:TEMP 'lcoj-domjudge-offline.tar'
        Write-Info "Giai nen ra $tmpTar..."
        $in  = [System.IO.File]::OpenRead($ImageFile)
        try {
            $gzip = [System.IO.Compression.GZipStream]::new($in, [System.IO.Compression.CompressionMode]::Decompress)
            try {
                $out = [System.IO.File]::Create($tmpTar)
                try { $gzip.CopyTo($out) } finally { $out.Dispose() }
            } finally { $gzip.Dispose() }
        } finally { $in.Dispose() }

        & docker load -i $tmpTar
        $loadCode = $LASTEXITCODE
        Remove-Item -LiteralPath $tmpTar -Force -ErrorAction SilentlyContinue
    } else {
        & docker load -i $ImageFile
        $loadCode = $LASTEXITCODE
    }
} finally {
    $ErrorActionPreference = $prev
}

if ($loadCode -ne 0) {
    Write-Err "docker load that bai (exit $loadCode)."
    exit 1
}
Write-Ok 'Da nap image'

foreach ($img in @('mariadb:10.11', 'domjudge/domserver:latest', 'domjudge/judgehost:latest')) {
    $null = & docker image inspect $img 2>$null
    if ($LASTEXITCODE -eq 0) { Write-Ok $img } else { Write-Warn "$img - KHONG tim thay sau khi load" }
}

# ---------------------------------------------------------------------------
#  Kiem tra giao dien
# ---------------------------------------------------------------------------
Write-Step 'Kiem tra giao dien custom-ui'
$tplDir = Join-Path $Root 'custom-ui/templates'
$pubDir = Join-Path $Root 'custom-ui/public'
$tplCount = if (Test-Path -LiteralPath $tplDir) { @(Get-ChildItem -LiteralPath $tplDir -Recurse -File -Force -ErrorAction SilentlyContinue).Count } else { 0 }
$pubCount = if (Test-Path -LiteralPath $pubDir) { @(Get-ChildItem -LiteralPath $pubDir -Recurse -File -Force -ErrorAction SilentlyContinue).Count } else { 0 }

if ($tplCount -eq 0 -or $pubCount -eq 0) {
    Write-Err 'custom-ui/templates hoac custom-ui/public dang rong.'
    Write-Host '  Bind-mount thu muc rong se lam trang web TRANG TRON.'
    Write-Host '  -> Chep thu muc custom-ui/ (tu Git hoac tu may da chay duoc) vao day,'
    Write-Host '     hoac dong goi lai voi export-offline.ps1 -IncludeUi'
    exit 1
}
Write-Ok "custom-ui/templates: $tplCount file"
Write-Ok "custom-ui/public: $pubCount file"

# ---------------------------------------------------------------------------
#  Khoi dong
# ---------------------------------------------------------------------------
$composeFile = Join-Path $Root 'docker-compose.yml'
if (-not (Test-Path -LiteralPath $composeFile)) {
    Write-Err 'Khong tim thay docker-compose.yml'
    exit 1
}

if ($Fresh) {
    Write-Warn 'Che do -Fresh: se XOA database va mat khau admin hien co.'
    $answer = Read-Host 'Go chinh xac "XOA" de tiep tuc'
    if ($answer -ne 'XOA') { Write-Info 'Da huy bo.'; exit 0 }
    $null = & docker compose -f $composeFile down -v 2>$null
    foreach ($v in @('lcoj-mariadb-data', 'lcoj-domserver-etc', 'lcoj-domserver-var')) {
        $null = & docker volume rm -f $v 2>$null
    }
    Write-Ok 'Da xoa du lieu cu'
}

Write-Step 'Khoi dong he thong'
& docker compose -f $composeFile up -d
if ($LASTEXITCODE -ne 0) {
    Write-Err 'docker compose up that bai.'
    exit 1
}

Write-Info 'Cho domserver khoi dong (toi da 5 phut)...'
$deadline = (Get-Date).AddMinutes(5)
$ready = $false
while ((Get-Date) -lt $deadline) {
    $null = & docker exec lcoj-domserver sh -c 'curl -sf http://localhost/api >/dev/null' 2>$null
    if ($LASTEXITCODE -eq 0) { $ready = $true; break }
    Start-Sleep -Seconds 5
}
if ($ready) { Write-Ok 'Domserver da san sang' } else { Write-Warn 'Chua san sang - xem: docker compose logs domserver' }

# ---------------------------------------------------------------------------
#  Mat khau admin
# ---------------------------------------------------------------------------
Write-Step 'THONG TIN DANG NHAP'
$adminPw = (@(& docker exec lcoj-domserver cat /opt/domjudge/domserver/etc/initial_admin_password.secret 2>$null) -join '').Trim()
if ($adminPw) { $adminPw = $adminPw.Trim() }

Write-Host '   +----------------------------------------------------------+' -ForegroundColor Green
Write-Host '   |            DANG NHAP DOMJUDGE / LCOJ                     |' -ForegroundColor Green
Write-Host '   +----------------------------------------------------------+' -ForegroundColor Green
Write-Host '   |  URL      : http://localhost:8080' -ForegroundColor Green
Write-Host '   |  Tai khoan: admin' -ForegroundColor Green
if ($adminPw) {
    Write-Host "   |  Mat khau : $adminPw" -ForegroundColor Green
} else {
    Write-Host '   |  Mat khau : (chua doc duoc)' -ForegroundColor Yellow
}
Write-Host '   +----------------------------------------------------------+' -ForegroundColor Green
Write-Host ''
Write-Host '   Lenh thuong dung:' -ForegroundColor Cyan
Write-Host '     docker compose up -d'
Write-Host '     docker compose down'
Write-Host '     docker compose logs -f domserver'
Write-Host '     docker logs -f lcoj-judgehost'
Write-Host ''
