<#
.SYNOPSIS
  把 LuaUI/ 下的脚本同步进模拟器工作区存档（terrain-demo.save.json）。

.DESCRIPTION
  模拟器存档把脚本源码内嵌在 assets.scripts 里，所以改了 LuaUI/*.lua 后必须跑一次本脚本，
  否则 npm run sim 跑的还是旧代码。走模拟器自带的 addScript / updateScript / save 接口，
  只覆盖内容有变化的脚本，并补上存档里缺失的新脚本。

  用法（先把 npm run sim 换成占用的端口起起来）：
    pwsh -File 工具/sim-sync.ps1 -Port 4401
#>
param(
    [int]$Port = 4401,
    [string]$SavePath = 'terrain-demo.save.json'
)

$ErrorActionPreference = 'Stop'
$base = "http://127.0.0.1:$Port"
$sid = [guid]::NewGuid().ToString()

function PostJson($url, $obj) {
    $json = $obj | ConvertTo-Json -Depth 20 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    Invoke-RestMethod -Uri $url -Method Post -ContentType 'application/json; charset=utf-8' -Body $bytes
}

$luaRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\LuaUI')).Path
$files = Get-ChildItem $luaRoot -Recurse -File -Filter *.lua |
    Where-Object { $_.FullName -notmatch '\\tools\\' -and $_.FullName -notmatch '\\sim-workspace\\' }
$sources = @{}
foreach ($f in $files) {
    $rel = $f.FullName.Substring($luaRoot.Length + 1).Replace('\', '/')
    $sources[$rel] = [System.IO.File]::ReadAllText($f.FullName)
}

# 测试台存档由 LuaUI/sim-workspace/build-demo-save.mjs 生成（节点树、脚本映射与源码快照都在那边拼），
# 它生成的「碰撞箱」模板索引与仓库 WorldConfig 一致（1073741865），所以这里不再做索引替换。
# 只做在线补丁：把磁盘上改过的 .lua 内容推回运行中的模拟器存档。

$snap = (PostJson "$base/editor/api/load-archive" @{ sessionId = $sid; path = $SavePath }).value.snapshot
$rev = $snap.version
$changed = 0
$added = 0

foreach ($s in $snap.scripts) {
    if ($sources.ContainsKey($s.path) -and $sources[$s.path] -ne $s.source) {
        $r = PostJson "$base/editor/api/patch" @{
            sessionId = $sid
            op        = @{ op = 'updateScript'; id = $s.id; source = $sources[$s.path]; expectedRevision = $rev }
        }
        $rev = $r.value.version
        $changed++
        Write-Output "更新 $($s.path)"
    }
}
$known = @{}
foreach ($s in $snap.scripts) { $known[$s.path] = $true }
foreach ($p in $sources.Keys) {
    if (-not $known.ContainsKey($p)) {
        $r = PostJson "$base/editor/api/patch" @{
            sessionId = $sid
            op        = @{ op = 'addScript'; path = $p; source = $sources[$p]; expectedRevision = $rev }
        }
        $rev = $r.value.version
        $added++
        Write-Output "新增 $p"
    }
}

$save = PostJson "$base/editor/api/save" @{ sessionId = $sid; path = $SavePath; expectedRevision = $rev }
if (-not $save.ok) { throw "保存失败：$($save.error)" }
Write-Output "同步完成：更新 $changed 个、新增 $added 个，存档 $SavePath 已写入（revision $($rev + $changed + $added)）"
