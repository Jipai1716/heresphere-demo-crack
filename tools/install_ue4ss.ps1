#Requires -Version 5.1
<#
  install_ue4ss.ps1 — 给 HereSphere Demo 装上 UE4SS + HSDemoBypass mod
  可重复执行（幂等）；不改游戏 exe，只加代理 DLL 和 ue4ss 目录。

  用法:
    powershell -File install_ue4ss.ps1 -GameDir "<GAME_DIR>"
    powershell -File install_ue4ss.ps1 -GameDir "<GAME_DIR>" -Uninstall
    # 也可先设置环境变量 HERESPHERE_DIR，省略 -GameDir
#>
[CmdletBinding()]
param(
    [string]$GameDir = $env:HERESPHERE_DIR,
    [string]$Ue4ssVersion = "v4.0.0",
    [string]$Ue4ssZipSha256 = "251ad0d1381a241750e036f5918cbf2b5d7ec58ebc608cb2dd09d459d0c81e45",
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # 关掉进度条，IWR 快一个数量级
if (-not $GameDir) { throw "需要 -GameDir，或设置环境变量 HERESPHERE_DIR 指向 HereSphere Demo 目录" }
$win64 = Join-Path $GameDir 'HereSphere\Binaries\Win64'
$exe   = Join-Path $win64 'HereSphere-Win64-Shipping.exe'
$modSrc = Join-Path $PSScriptRoot '..\ue4ss\Mods\HSDemoBypass'

if (-not (Test-Path $exe)) { throw "找不到游戏 exe: $exe" }

if ($Uninstall) {
    Remove-Item (Join-Path $win64 'dwmapi.dll') -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $win64 'ue4ss') -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $win64 'UE4SS.dll') -Force -ErrorAction SilentlyContinue
    Remove-Item (Join-Path $win64 'UE4SS-settings.ini') -Force -ErrorAction SilentlyContinue
    Write-Host "已卸载 UE4SS（游戏 exe 未动）。" -ForegroundColor Yellow
    return
}

# 1) 备份 exe（只做一次）
$bak = "$exe.ori-bak"
if (-not (Test-Path $bak)) {
    Copy-Item $exe $bak
    $h = (Get-FileHash $bak -Algorithm SHA256).Hash
    Write-Host "已备份 exe -> $bak" -ForegroundColor Green
    Write-Host "原始 sha256 = $h"
}

# 2) 下载 UE4SS
$tmp = Join-Path $env:TEMP "ue4ss_$Ue4ssVersion.zip"
$need = $true
if (Test-Path $tmp) {
    $sha0 = (Get-FileHash $tmp -Algorithm SHA256).Hash.ToLower()
    if (-not $Ue4ssZipSha256 -or $sha0 -eq $Ue4ssZipSha256) { $need = $false }
    else { Remove-Item $tmp -Force }   # 半截下载或版本不符，重下
}
if ($need) {
    $url = "https://github.com/UE4SS-RE/RE-UE4SS/releases/download/$Ue4ssVersion/UE4SS_$Ue4ssVersion.zip"
    Write-Host "下载 $url"
    for ($i = 1; $i -le 3; $i++) {
        try { Invoke-WebRequest -Uri $url -OutFile $tmp -UseBasicParsing; break }
        catch { Write-Host "第 $i 次下载失败: $_"; Start-Sleep 3 }
    }
}
$sha = (Get-FileHash $tmp -Algorithm SHA256).Hash.ToLower()
if ($Ue4ssZipSha256 -and $sha -ne $Ue4ssZipSha256) {
    throw "UE4SS zip 校验失败: $sha != $Ue4ssZipSha256"
}
Write-Host "zip sha256 ok: $sha" -ForegroundColor Green

# 3) 解压（v4 布局: 根下 dwmapi.dll + ue4ss\；旧版: 根下 <version>\...）
$stage = Join-Path $env:TEMP "ue4ss_stage"
Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
Expand-Archive -Path $tmp -DestinationPath $stage -Force
if (Test-Path (Join-Path $stage 'dwmapi.dll')) {
    $root = $stage
} else {
    $root = (Get-ChildItem $stage -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'dwmapi.dll') -or (Test-Path (Join-Path $_.FullName 'ue4ss')) } | Select-Object -First 1).FullName
    if (-not $root) { $root = $stage }
}

# 4) 安装：代理 DLL 放 Win64，其余全部放 Win64\ue4ss
Copy-Item (Join-Path $root 'dwmapi.dll') $win64 -Force
New-Item -ItemType Directory -Force -Path (Join-Path $win64 'ue4ss') | Out-Null
$srcUe4ss = Join-Path $root 'ue4ss'
if (Test-Path $srcUe4ss) {
    Copy-Item (Join-Path $srcUe4ss '*') (Join-Path $win64 'ue4ss') -Recurse -Force
} else {
    Copy-Item (Join-Path $root '*') (Join-Path $win64 'ue4ss') -Recurse -Force -Exclude 'dwmapi.dll'
}
Write-Host "UE4SS $Ue4ssVersion 已装入 $win64\ue4ss" -ForegroundColor Green

# 5) 装 mod
$ue4ssDir = Join-Path $win64 'ue4ss'
$modsDir  = Join-Path $ue4ssDir 'Mods'
$dstMod   = Join-Path $modsDir 'HSDemoBypass'
New-Item -ItemType Directory -Force -Path $dstMod | Out-Null
Copy-Item (Join-Path $modSrc 'scripts') -Destination $dstMod -Recurse -Force
Copy-Item (Join-Path $modSrc 'enabled.txt') -Destination $dstMod -Force
# 清掉早期版本误放到 Mods 根目录的副本
Remove-Item (Join-Path $modsDir 'scripts') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $modsDir 'enabled.txt') -Force -ErrorAction SilentlyContinue

$modsTxt = Join-Path $modsDir 'mods.txt'
if (-not (Test-Path $modsTxt)) { Set-Content -Path $modsTxt -Value "; UE4SS mod list" -Encoding utf8 }
$lines = Get-Content $modsTxt
if ($lines -notmatch '^\s*HSDemoBypass\s*:') {
    Add-Content $modsTxt -Value 'HSDemoBypass : 1' -Encoding utf8
}
Write-Host "HSDemoBypass mod 已启用" -ForegroundColor Green

# 6) 调整 settings
$ini = Join-Path $ue4ssDir 'UE4SS-settings.ini'
if (Test-Path $ini) {
    $t = Get-Content $ini -Raw
    $t = $t -replace '(?m)^\s*GuiConsoleEnabled\s*=.*$', 'GuiConsoleEnabled = 0'
    $t = $t -replace '(?m)^\s*ConsoleEnabled\s*=.*$',   'ConsoleEnabled = 1'
    $t = $t -replace '(?m)^\s*EnableAutoReloadingLuaMods\s*=.*$', 'EnableAutoReloadingLuaMods = 1'
    Set-Content -Path $ini -Value $t -Encoding utf8
    Write-Host "已调整 $ini"
}

Write-Host ""
Write-Host "完成。从 Steam 启动 HereSphere Demo（或直接运行 exe）即可。" -ForegroundColor Cyan
Write-Host "验证: 播放到一半按暂停，不再弹购买提示；日志见 $ue4ssDir\UE4SS.log"
Write-Host ""
Write-Host "临时禁用(不删文件): 启动参数加 --disable-ue4ss"
Write-Host "彻底卸载: pwsh -File install_ue4ss.ps1 -Uninstall"
Write-Host "还原 exe(若打过静态补丁): python tools\patch_exe.py --restore"
