<#
.SYNOPSIS
    Cai dat LCOJ / DOMjudge bang Docker tren Windows (Docker Desktop + WSL2).

.DESCRIPTION
    Script nay giai quyet van de "con ga - qua trung":

      * Container domserver CHI co giao dien khi webapp/templates + webapp/public
        con nguyen trong image.
      * Repo lai bind-mount ./custom-ui/templates va ./custom-ui/public vao
        dung 2 thu muc do.
      * Neu bind-mount vao thu muc RONG, Docker se che mat noi dung goc cua
        image -> trang web trang tron.

    Vi vay script chia lam 3 buoc:

      Buoc 1  Chay rieng mariadb + domserver, TAM THOI khong gan volume
              ./custom-ui (dung file docker-compose.init.yml).
      Buoc 2  Cho domserver khoi tao xong, roi `docker cp` giao dien goc ra
              ./custom-ui/ tren may that.
      Buoc 3  Chay lai day du ca 3 service bang docker-compose.yml (co volume
              giao dien), roi in mat khau admin ra man hinh.

.PARAMETER Force
    Ghi de len ./custom-ui/ du thu muc da co noi dung (mac dinh la KHONG ghi de
    de tranh lam mat cac thay doi giao dien ban da sua).

.PARAMETER SkipExtract
    Bo qua buoc 2. Dung khi ./custom-ui/ da co giao dien san (vi du: clone repo
    da commit san giao dien, hoac khoi phuc tu backup).

.PARAMETER Fresh
    Xoa sach MOI DU LIEU (database, mat khau admin, trang thai judgehost) va cai
    lai tu dau. Chi dung khi ban muon lam lai tu con so 0.

.PARAMETER TimeoutMinutes
    Thoi gian toi da (phut) cho moi buoc cho. Mac dinh 15.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\setup.ps1

.EXAMPLE
    .\setup.ps1 -SkipExtract
    # Da co custom-ui/ trong Git, chi can bat he thong.

.EXAMPLE
    .\setup.ps1 -Fresh
    # Xoa database cu va cai lai tu dau (mat toan bo contest da tao).
#>

[CmdletBinding()]
param(
    [switch] $Force,
    [switch] $SkipExtract,
    [switch] $Fresh,
    [int]    $TimeoutMinutes = 15
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
#  Duong dan & hang so
# ---------------------------------------------------------------------------
$Root        = $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($Root)) { $Root = (Get-Location).Path }

$CustomUi    = Join-Path $Root 'custom-ui'
$InitFile    = 'docker-compose.init.yml'
$FullFile    = 'docker-compose.yml'
$Domserver   = 'lcoj-domserver'
$Judgehost   = 'lcoj-judgehost'
$WebappPath  = '/opt/domjudge/domserver/webapp'
$AdminPwPath = '/opt/domjudge/domserver/etc/initial_admin_password.secret'
$Url         = 'http://localhost:8080'

$Script:NativeExitCode = 0
$SkipCopy = $false

# ---------------------------------------------------------------------------
#  In man hinh (dung ASCII de tranh loi font tren console Windows)
# ---------------------------------------------------------------------------
function Write-Step { param([string] $m) Write-Host ''; Write-Host "=== $m ===" -ForegroundColor Cyan }
function Write-Ok   { param([string] $m) Write-Host "[ok]   $m" -ForegroundColor Green }
function Write-Info { param([string] $m) Write-Host "[..]   $m" }
function Write-Warn { param([string] $m) Write-Host "[!]    $m" -ForegroundColor Yellow }
function Write-Err  { param([string] $m) Write-Host "[loi]  $m" -ForegroundColor Red }

# ---------------------------------------------------------------------------
#  Chay lenh ben ngoai (docker, robocopy...)
# ---------------------------------------------------------------------------
function Invoke-Native {
    <#
        Ly do phai co ham nay: tren PowerShell 5.1, neu $ErrorActionPreference
        = 'Stop' thi mot lenh native ghi ra stderr (docker luon lam vay, ke ca
        khi thanh cong) se bi coi la loi va nem NativeCommandError.
        Ham nay tam ha xuong 'Continue' va ghi lai exit code vao
        $Script:NativeExitCode de cac buoc sau kiem tra.
    #>
    param(
        [Parameter(Mandatory)] [string] $Exe,
        [string[]] $Arguments = @(),
        [switch]   $IgnoreExitCode
    )

    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        & $Exe @Arguments
        $Script:NativeExitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prev
    }

    if (-not $IgnoreExitCode -and $Script:NativeExitCode -ne 0) {
        throw "Lenh that bai (exit $Script:NativeExitCode): $Exe $($Arguments -join ' ')"
    }
}

function Invoke-Compose {
    param(
        [Parameter(Mandatory)] [string]   $File,
        [Parameter(Mandatory)] [string[]] $Arguments,
        [switch] $IgnoreExitCode
    )
    Invoke-Native -Exe 'docker' `
        -Arguments (@('compose', '-f', (Join-Path $Root $File)) + $Arguments) `
        -IgnoreExitCode:$IgnoreExitCode
}

function Test-DockerRunning {
    if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { return $false }
    Invoke-Native -Exe 'docker' -Arguments @('info', '--format', '{{.ServerVersion}}') -IgnoreExitCode
    return ($Script:NativeExitCode -eq 0)
}

function Test-ContainerRunning {
    param([Parameter(Mandatory)] [string] $Name)
    # Dung Invoke-Native de khong bi NativeCommandError khi container khong ton tai
    $raw = @()
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $raw = @(& docker inspect -f '{{.State.Running}}' $Name 2>$null)
    } finally {
        $ErrorActionPreference = $prev
    }
    if ($LASTEXITCODE -ne 0) { return $false }
    return (($raw -join '').Trim() -eq 'true')
}

function Test-FileInContainer {
    param(
        [Parameter(Mandatory)] [string] $Name,
        [Parameter(Mandatory)] [string] $Path
    )
    Invoke-Native -Exe 'docker' -Arguments @('exec', $Name, 'test', '-e', $Path) -IgnoreExitCode
    return ($Script:NativeExitCode -eq 0)
}

function Test-DomserverReady {
    <#
        domserver "xong" khi:
          - container dang chay, VA
          - giao dien goc da duoc cai (co base.html.twig + index.php), VA
          - nginx + php-fpm da san sang va API tra loi (healthcheck cua image).
    #>
    if (-not (Test-ContainerRunning $Domserver)) { return $false }
    if (-not (Test-FileInContainer -Name $Domserver -Path "$WebappPath/templates/base.html.twig")) { return $false }
    if (-not (Test-FileInContainer -Name $Domserver -Path "$WebappPath/public/index.php")) { return $false }

    Invoke-Native -Exe 'docker' -Arguments @('exec', $Domserver, 'sh', '-c', 'curl -sf http://localhost/api >/dev/null') -IgnoreExitCode
    return ($Script:NativeExitCode -eq 0)
}

function Wait-Until {
    param(
        [Parameter(Mandatory)] [scriptblock] $Condition,
        [int] $TimeoutSec = 120,
        [int] $Interval   = 5
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $result = $false
        try { $result = [bool](& $Condition) } catch { $result = $false }
        if ($result) { return $true }
        Start-Sleep -Seconds $Interval
    }
    return $false
}

function Get-AdminPassword {
    <#
        Doc /opt/domjudge/domserver/etc/initial_admin_password.secret trong
        container. Tra ve $null neu khong doc duoc (de con in huong dan).
    #>
    if (-not (Test-ContainerRunning $Domserver)) { return $null }

    $raw = @()
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $raw = @(& docker exec $Domserver cat $AdminPwPath 2>$null)
    } finally {
        $ErrorActionPreference = $prev
    }
    if ($LASTEXITCODE -ne 0 -or $raw.Count -eq 0) { return $null }

    $value = ($raw -join '').Trim()
    # File secret sinh chuoi kieu "x7kPq2mN" - loc bo truong hop log dong lenh.
    if ([string]::IsNullOrWhiteSpace($value)) { return $null }
    return $value
}

function Test-PortFree {
    param([int] $Port = 8080)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $client.Connect('127.0.0.1', $Port)
        return $false          # ket noi duoc => dang co nguoi dung
    } catch {
        return $true           # khong ket noi duoc => port dang trong
    } finally {
        $client.Close()
    }
}

function Get-FileCount {
    param([string] $Path)
    if (-not (Test-Path -LiteralPath $Path)) { return 0 }
    return @(Get-ChildItem -LiteralPath $Path -Recurse -File -Force -ErrorAction SilentlyContinue).Count
}

function New-DirectoryIfMissing {
    param([string] $Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

# ---------------------------------------------------------------------------
#  BAT DAU
# ---------------------------------------------------------------------------
Write-Host ''
Write-Host '############################################################' -ForegroundColor Cyan
Write-Host '#   LCOJ - DOMjudge Docker Setup (Windows / WSL2)           #' -ForegroundColor Cyan
Write-Host '############################################################' -ForegroundColor Cyan
Write-Host ''
Write-Info "Thu muc lam viec : $Root"
Write-Info "Giao dien LCOJ   : $CustomUi"
Write-Info "Dia chi web      : $Url"
Write-Host ''

# ---------------------------------------------------------------------------
#  0. Kiem tra moi truong
# ---------------------------------------------------------------------------
Write-Step 'Kiem tra moi truong'

foreach ($f in @($FullFile, $InitFile)) {
    if (-not (Test-Path -LiteralPath (Join-Path $Root $f))) {
        Write-Err "Thieu file $f trong $Root"
        Write-Host '  -> Hay chay script nay ngay trong thu muc repo domjudge-installer.'
        exit 1
    }
}
Write-Ok "Da thay $FullFile va $InitFile"

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Write-Err 'Khong tim thay lenh "docker".'
    Write-Host '  -> Cai Docker Desktop: https://www.docker.com/products/docker-desktop/'
    Write-Host '  -> Sau khi cai, MO Docker Desktop va doi den khi bao "Engine running".'
    exit 1
}

if (-not (Test-DockerRunning)) {
    Write-Err 'Docker Desktop chua chay (khong ket noi duoc Docker engine).'
    Write-Host '  -> Mo Docker Desktop, doi den khi goc trai duoi hien "Engine running".'
    Write-Host '  -> Neu o WSL2: bat Settings > Resources > WSL integration.'
    exit 1
}
Write-Ok 'Docker da san sang'

Invoke-Native -Exe 'docker' -Arguments @('compose', 'version') -IgnoreExitCode
if ($Script:NativeExitCode -ne 0) {
    Write-Err 'Khong tim thay "docker compose" (Compose v2).'
    Write-Host '  -> Docker Desktop ban moi deu kem Compose v2. Hay cap nhat Docker Desktop.'
    exit 1
}
Write-Ok 'docker compose v2 da san sang'

if (-not (Test-PortFree -Port 8080)) {
    Write-Warn 'Port 8080 dang bi chiem (co the chinh la container lcoj-domserver cu).'
}

# ---------------------------------------------------------------------------
#  1. Don dep / chuan bi du lieu
# ---------------------------------------------------------------------------
Write-Step 'Chuan bi'
New-DirectoryIfMissing $CustomUi

if ($Fresh) {
    Write-Warn 'Che do -Fresh: se XOA database, mat khau admin va trang thai judgehost.'
    $answer = Read-Host 'Go chinh xac "XOA" de tiep tuc'
    if ($answer -ne 'XOA') {
        Write-Info 'Da huy bo.'
        exit 0
    }

    Write-Info 'Dung va xoa container/volume cu...'
    Invoke-Compose -File $FullFile -Arguments @('down', '-v', '--remove-orphans') -IgnoreExitCode
    Invoke-Compose -File $InitFile -Arguments @('down', '-v', '--remove-orphans') -IgnoreExitCode

    foreach ($v in @('lcoj-mariadb-data', 'lcoj-domserver-etc', 'lcoj-domserver-var')) {
        Invoke-Native -Exe 'docker' -Arguments @('volume', 'rm', '-f', $v) -IgnoreExitCode
    }
    Write-Ok 'Da xoa du lieu cu'
} else {
    Write-Info 'Dung cac container dang chay (giu nguyen du lieu)...'
    Invoke-Compose -File $FullFile -Arguments @('down') -IgnoreExitCode
    Invoke-Compose -File $InitFile -Arguments @('down') -IgnoreExitCode
}

# ---------------------------------------------------------------------------
#  BUOC 1 - Chay domserver "tran" (chua gan volume giao dien)
# ---------------------------------------------------------------------------
if (-not $SkipExtract) {

    Write-Step 'BUOC 1/3 - Khoi tao domserver (chua gan volume giao dien)'
    Write-Info 'Lan dau mat 3-10 phut: container phai cai schema database, bat nginx/php-fpm.'
    Write-Info "Theo doi song song: docker compose -f $InitFile logs -f domserver"
    Write-Host ''

    Invoke-Compose -File $InitFile -Arguments @('up', '-d')
    Write-Ok 'Da khoi dong mariadb + domserver'

    $timeoutSec = $TimeoutMinutes * 60
    Write-Info "Cho domserver san sang (toi da $TimeoutMinutes phut)..."

    $ready = Wait-Until -TimeoutSec $timeoutSec -Interval 5 -Condition { Test-DomserverReady }

    if (-not $ready) {
        Write-Err "domserver khong san sang sau $TimeoutMinutes phut."
        Write-Host ''
        Write-Host '  ----- 40 dong log cuoi cua domserver -----'
        Invoke-Native -Exe 'docker' -Arguments @('logs', '--tail', '40', $Domserver) -IgnoreExitCode
        Write-Host '  ------------------------------------------'
        Write-Host ''
        Write-Host '  Goi y:'
        Write-Host '   - Lan dau setup can Internet de tai goi/nang cap; kiem tra mang.'
        Write-Host '   - May cham: .\setup.ps1 -TimeoutMinutes 30'
        Write-Host "   - Log day du: docker compose -f $InitFile logs domserver"
        exit 1
    }
    Write-Ok 'domserver da san sang (database + web server)'

    # -----------------------------------------------------------------------
    #  BUOC 2 - Chep giao dien goc ra ./custom-ui
    # -----------------------------------------------------------------------
    Write-Step 'BUOC 2/3 - Chep giao dien goc tu container ra ./custom-ui'

    $templatesDir = Join-Path $CustomUi 'templates'
    $publicDir    = Join-Path $CustomUi 'public'
    $tplExisting  = Get-FileCount $templatesDir
    $pubExisting  = Get-FileCount $publicDir

    # Repo moi clone chi co .gitkeep + README (vai file) => coi nhu CHUA co giao
    # dien, chep thang khong can hoi. Chi hoi khi thuc su da co giao dien.
    $hasRealUi = (($tplExisting + $pubExisting) -gt 10)

    if ($hasRealUi -and -not $Force) {
        Write-Warn "custom-ui/ dang co giao dien ($tplExisting template + $pubExisting file public)."
        Write-Warn 'Khong tu dong ghi de de tranh mat thay doi. Lua chon:'
        Write-Host '   - Chi bat he thong, giu giao dien : .\setup.ps1 -SkipExtract'
        Write-Host '   - Chep lai ban goc tu container   : .\setup.ps1 -Force'
        $answer = Read-Host 'Ghi de bang ban goc tu container? (go "co" de dong y)'
        if ($answer -ne 'co') {
            Write-Info 'Bo qua buoc chep giao dien, giu nguyen custom-ui/ hien tai.'
            $SkipCopy = $true
        }
    }

    if ($SkipCopy) {
        # Nguoi dung khong muon chep de: NHUNG neu ban goc khong ton tai thi
        # bind-mount se lam trang web trang. Chi cho phep chay tiep khi ban goc
        # con du (dang la giao dien LCOJ da tuy bien).
        if (-not (Test-Path -LiteralPath (Join-Path $templatesDir 'base.html.twig'))) {
            Write-Err 'Khong the chay tiep: thieu file goc quan trong.'
            Write-Host "  Khong tim thay: $templatesDir\base.html.twig"
            Write-Host '  -> Chay lai voi -Force de chep giao dien goc tu container.'
            exit 1
        }
        if (-not (Test-Path -LiteralPath (Join-Path $publicDir 'index.php'))) {
            Write-Err 'Khong the chay tiep: thieu file goc quan trong.'
            Write-Host "  Khong tim thay: $publicDir\index.php"
            Write-Host '  -> Chay lai voi -Force de chep giao dien goc tu container.'
            exit 1
        }
        Write-Ok 'Giao dien hien tai co du file goc (base.html.twig + index.php)'

        # Van phai dung container khoi tao, neu khong buoc 3 se bi trung ten
        # container/port. Database nam trong volume nen khong mat.
        Write-Info 'Dung container khoi tao (giu nguyen database)...'
        Invoke-Compose -File $InitFile -Arguments @('down') -IgnoreExitCode
    }

    if (-not $SkipCopy) {
        New-DirectoryIfMissing $templatesDir
        New-DirectoryIfMissing $publicDir

        $tmpTpl = Join-Path $CustomUi '.tmp-templates'
        $tmpPub = Join-Path $CustomUi '.tmp-public'
        foreach ($d in @($tmpTpl, $tmpPub)) {
            if (Test-Path -LiteralPath $d) { Remove-Item -LiteralPath $d -Recurse -Force }
        }

        Write-Info 'docker cp templates ...'
        Invoke-Native -Exe 'docker' -Arguments @('cp', "${Domserver}:$WebappPath/templates", $tmpTpl)
        Write-Info 'docker cp public ...'
        Invoke-Native -Exe 'docker' -Arguments @('cp', "${Domserver}:$WebappPath/public", $tmpPub)

        if (-not (Test-Path -LiteralPath $tmpTpl)) { Write-Err 'docker cp templates that bai.'; exit 1 }
        if (-not (Test-Path -LiteralPath $tmpPub)) { Write-Err 'docker cp public that bai.'; exit 1 }

        Write-Info 'Sao chep vao custom-ui/ (giu nguyen README/.gitkeep cua repo)...'
        $rcArgs = @('/E', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')

        Invoke-Native -Exe 'robocopy' -Arguments (@($tmpTpl, $templatesDir) + $rcArgs + @('/XF', 'README.md')) -IgnoreExitCode
        if ($Script:NativeExitCode -ge 8) { Write-Err "robocopy templates that bai (exit $Script:NativeExitCode)."; exit 1 }

        Invoke-Native -Exe 'robocopy' -Arguments (@($tmpPub, $publicDir) + $rcArgs + @('/XF', 'README.md')) -IgnoreExitCode
        if ($Script:NativeExitCode -ge 8) { Write-Err "robocopy public that bai (exit $Script:NativeExitCode)."; exit 1 }

        Remove-Item -LiteralPath $tmpTpl -Recurse -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $tmpPub -Recurse -Force -ErrorAction SilentlyContinue

        $tplCount = Get-FileCount $templatesDir
        $pubCount = Get-FileCount $publicDir
        Write-Ok "custom-ui/templates : $tplCount file"
        Write-Ok "custom-ui/public    : $pubCount file"

        if ($tplCount -lt 10 -or $pubCount -lt 10) {
            Write-Err 'So file chep duoc qua it, co ve buoc chep da loi.'
            Write-Host "  Kiem tra lai: docker exec $Domserver ls $WebappPath/templates"
            exit 1
        }

        # Da co ban goc => gio moi duoc phep bind-mount. Dung container khoi tao
        # cho sach truoc khi chay ban day du (giu nguyen database trong volume).
        Write-Info 'Dung container khoi tao (giu nguyen database)...'
        Invoke-Compose -File $InitFile -Arguments @('down') -IgnoreExitCode
    }
} else {
    Write-Step 'BUOC 1-2/3 - Bo qua (dung giao dien co san trong custom-ui/)'
    $tplCount = Get-FileCount (Join-Path $CustomUi 'templates')
    $pubCount = Get-FileCount (Join-Path $CustomUi 'public')

    if ($tplCount -eq 0 -or $pubCount -eq 0) {
        Write-Err 'custom-ui/templates hoac custom-ui/public dang rong.'
        Write-Host '  Bind-mount thu muc rong se lam trang web TRANG TRON.'
        Write-Host '  -> Chay lai khong co -SkipExtract de lay giao dien goc:'
        Write-Host '         .\setup.ps1'
        exit 1
    }
    Write-Ok "custom-ui/templates : $tplCount file"
    Write-Ok "custom-ui/public    : $pubCount file"
}

# ---------------------------------------------------------------------------
#  BUOC 3 - Chay day du 3 service voi volume giao dien
# ---------------------------------------------------------------------------
Write-Step 'BUOC 3/3 - Khoi dong day du (mariadb + domserver + judgehost)'
Write-Info 'Sua giao dien: thay doi file trong custom-ui/ roi F5 (APP_ENV=dev khong cache).'
Write-Host ''

Invoke-Compose -File $FullFile -Arguments @('up', '-d')

Write-Info 'Cho domserver san sang voi giao dien LCOJ...'
$ready = Wait-Until -TimeoutSec ($TimeoutMinutes * 60) -Interval 5 -Condition { Test-DomserverReady }

if ($ready) {
    Write-Ok 'He thong da san sang'
} else {
    Write-Warn "Domserver chua san sang sau $TimeoutMinutes phut."
    Write-Warn "Xem log: docker compose -f $FullFile logs --tail 50 domserver"
}

# ---------------------------------------------------------------------------
#  In thong tin dang nhap
# ---------------------------------------------------------------------------
Write-Step 'THONG TIN DANG NHAP'

$adminPw = Get-AdminPassword

Write-Info 'Trang thai container:'
Invoke-Native -Exe 'docker' -Arguments @('compose', '-f', (Join-Path $Root $FullFile), 'ps') -IgnoreExitCode
Write-Host ''

Write-Host '   +----------------------------------------------------------+' -ForegroundColor Green
Write-Host '   |            DANG NHAP DOMJUDGE / LCOJ                     |' -ForegroundColor Green
Write-Host '   +----------------------------------------------------------+' -ForegroundColor Green
Write-Host "   |  URL      : $Url" -ForegroundColor Green
Write-Host '   |  Tai khoan: admin' -ForegroundColor Green
if ($adminPw) {
    Write-Host "   |  Mat khau : $adminPw" -ForegroundColor Green
} else {
    Write-Host '   |  Mat khau : (chua doc duoc - xem lenh ben duoi)' -ForegroundColor Yellow
}
Write-Host '   +----------------------------------------------------------+' -ForegroundColor Green
Write-Host ''
Write-Host '   Mat khau judgehost (co dinh trong docker-compose.yml):' -ForegroundColor Green
Write-Host '       lcoj_judge_secret' -ForegroundColor Green
Write-Host ''

if (-not $adminPw) {
    Write-Info 'Doc lai mat khau admin bat cu luc nao:'
    Write-Host "       docker exec $Domserver cat $AdminPwPath"
    Write-Host ''
}

# ---------------------------------------------------------------------------
#  Kiem tra judgehost
# ---------------------------------------------------------------------------
Write-Step 'KIEM TRA JUDGEHOST'
Start-Sleep -Seconds 3

$judgeLog = ''
if (Test-ContainerRunning $Judgehost) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $judgeLog = (@(& docker logs --tail 25 $Judgehost 2>&1) -join "`n")
    } finally {
        $ErrorActionPreference = $prev
    }
}

if ($judgeLog -match 'cgroup' -and $judgeLog -match '(?i)error|cannot|unable') {
    Write-Warn 'Judgehost bao loi cgroup. Loi thuong gap tren Windows/WSL2:'
    Write-Host '   - Cap nhat Docker Desktop len ban moi nhat (can cgroup v2 + cgroupns=host).'
    Write-Host '   - Settings > General: bat "Use the WSL 2 based engine".'
    Write-Host "   - Log day du: docker logs $Judgehost"
} else {
    Write-Ok "Da khoi dong judgehost (xem log: docker logs -f $Judgehost)"
}

Write-Host ''
Write-Step 'HOAN TAT'
Write-Host '   Lenh thuong dung:'
Write-Host '     docker compose up -d               # bat he thong'
Write-Host '     docker compose down                # tat he thong (giu du lieu)'
Write-Host '     docker compose logs -f domserver   # log web server'
Write-Host "     docker logs -f $Judgehost          # log cham bai"
Write-Host ''
Write-Host '   Sua giao dien    : custom-ui/templates/*.twig, custom-ui/public/css/custom/'
Write-Host '   Dong goi offline : .\export-offline.ps1 -IncludeUi'
Write-Host ''
