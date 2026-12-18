param(
    [switch]$Restore,
    [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'

$I18nDir = $PSScriptRoot
$ThemeRoot = Split-Path -Parent $I18nDir
$SkinPath = Join-Path $ThemeRoot 'skin.json'
$DictPath = Join-Path $I18nDir 'zh-CN.json'
$BackupPath = Join-Path $I18nDir 'skin.en.backup.json'
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Read-Utf8Text {
    param([Parameter(Mandatory = $true)][string]$Path)
    return [System.IO.File]::ReadAllText($Path, $Utf8NoBom)
}

function Write-Utf8Text {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Content
    )
    [System.IO.File]::WriteAllText($Path, $Content, $Utf8NoBom)
}

if ($Restore) {
    if (-not (Test-Path -LiteralPath $BackupPath)) {
        Write-Error "未找到英文原版备份文件: $BackupPath"
        exit 1
    }
    $backupRaw = Read-Utf8Text -Path $BackupPath
    $null = $backupRaw | ConvertFrom-Json
    Write-Utf8Text -Path $SkinPath -Content $backupRaw
    Write-Host "[SpaceTheme 汉化] 已从备份恢复英文原版 skin.json。" -ForegroundColor Green
    exit 0
}

if (-not (Test-Path -LiteralPath $SkinPath)) {
    Write-Error "未找到 skin.json: $SkinPath"
    exit 1
}
if (-not (Test-Path -LiteralPath $DictPath)) {
    Write-Error "未找到汉化词典 zh-CN.json: $DictPath"
    exit 1
}

$skinRaw = Read-Utf8Text -Path $SkinPath
$skin = $skinRaw | ConvertFrom-Json
$dict = (Read-Utf8Text -Path $DictPath) | ConvertFrom-Json

# 构建中文名 -> 英文原键的反向索引，确保脚本可幂等重复执行
$cnCondToEn = @{}
foreach ($prop in $dict.conditions.PSObject.Properties) {
    $cnName = $prop.Value.name
    if ($cnName -and -not $cnCondToEn.ContainsKey($cnName)) {
        $cnCondToEn[$cnName] = $prop.Name
    }
}

$knownCnTabs = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($prop in $dict.tabs.PSObject.Properties) {
    $null = $knownCnTabs.Add([string]$prop.Value)
}

$knownCnSections = New-Object 'System.Collections.Generic.HashSet[string]'
foreach ($prop in $dict.sections.PSObject.Properties) {
    $null = $knownCnSections.Add([string]$prop.Value)
}

$hasEnglishKeys = $false
foreach ($prop in $skin.Conditions.PSObject.Properties) {
    if ($dict.conditions.PSObject.Properties[$prop.Name]) {
        $hasEnglishKeys = $true
        break
    }
}

if ($hasEnglishKeys -and -not $CheckOnly) {
    Write-Utf8Text -Path $BackupPath -Content $skinRaw
    Write-Host "[SpaceTheme 汉化] 已备份当前英文原版到: $BackupPath" -ForegroundColor Cyan
}

$translatedNow = 0
$alreadyTranslated = 0
$missingConditions = New-Object 'System.Collections.Generic.List[string]'
$missingTabs = New-Object 'System.Collections.Generic.HashSet[string]'
$missingSections = New-Object 'System.Collections.Generic.HashSet[string]'

$newSkin = [ordered]@{}

foreach ($topProp in $skin.PSObject.Properties) {
    $propName = $topProp.Name
    $propVal = $topProp.Value

    if ($propName -eq 'description') {
        if ($dict.meta.description) {
            $newSkin[$propName] = $dict.meta.description
        } else {
            $newSkin[$propName] = $propVal
        }
        continue
    }

    if ($propName -eq 'tags') {
        $mappedTags = @()
        foreach ($tag in $propVal) {
            $tagProp = $dict.meta.tags.PSObject.Properties[[string]$tag]
            if ($tagProp) {
                $mappedTags += [string]$tagProp.Value
            } else {
                $mappedTags += [string]$tag
            }
        }
        $newSkin[$propName] = @($mappedTags)
        continue
    }

    if ($propName -eq 'Conditions') {
        $newConditions = [ordered]@{}

        foreach ($condProp in $propVal.PSObject.Properties) {
            $origKey = $condProp.Name
            $origCond = $condProp.Value

            $enKey = $null
            if ($dict.conditions.PSObject.Properties[$origKey]) {
                $enKey = $origKey
                $translatedNow++
            } elseif ($cnCondToEn.ContainsKey($origKey)) {
                $enKey = $cnCondToEn[$origKey]
                $alreadyTranslated++
            } else {
                $missingConditions.Add($origKey)
            }

            $entry = if ($enKey) { $dict.conditions.$enKey } else { $null }
            $targetKey = if ($entry) { $entry.name } else { $origKey }

            $newCond = [ordered]@{}
            foreach ($cField in $origCond.PSObject.Properties) {
                $fName = $cField.Name
                $fVal = $cField.Value

                if ($fName -eq 'description') {
                    if ($entry -and $entry.description) {
                        $newCond[$fName] = $entry.description
                    } else {
                        $newCond[$fName] = $fVal
                    }
                    continue
                }

                if ($fName -eq 'tab') {
                    $tabKey = [string]$fVal
                    $tabProp = $dict.tabs.PSObject.Properties[$tabKey]
                    if ($tabProp) {
                        $newCond[$fName] = [string]$tabProp.Value
                    } elseif ($knownCnTabs.Contains($tabKey)) {
                        $newCond[$fName] = $tabKey
                    } else {
                        $null = $missingTabs.Add($tabKey)
                        $newCond[$fName] = $fVal
                    }
                    continue
                }

                if ($fName -eq 'section') {
                    $secKey = [string]$fVal
                    $secProp = $dict.sections.PSObject.Properties[$secKey]
                    if ($secProp) {
                        $newCond[$fName] = [string]$secProp.Value
                    } elseif ($knownCnSections.Contains($secKey)) {
                        $newCond[$fName] = $secKey
                    } else {
                        $null = $missingSections.Add($secKey)
                        $newCond[$fName] = $fVal
                    }
                    continue
                }

                if ($fName -eq 'default') {
                    $defStr = [string]$fVal
                    if ($entry -and $entry.values -and $entry.values.PSObject.Properties[$defStr]) {
                        $newCond[$fName] = [string]$entry.values.$defStr
                    } else {
                        $newCond[$fName] = $fVal
                    }
                    continue
                }

                if ($fName -eq 'values') {
                    $newValues = [ordered]@{}
                    foreach ($vProp in $fVal.PSObject.Properties) {
                        $vKey = $vProp.Name
                        if ($entry -and $entry.values -and $entry.values.PSObject.Properties[$vKey]) {
                            $mappedVKey = [string]$entry.values.$vKey
                        } else {
                            $mappedVKey = $vKey
                        }
                        $newValues[$mappedVKey] = $vProp.Value
                    }
                    $newCond[$fName] = $newValues
                    continue
                }

                $newCond[$fName] = $fVal
            }

            $newConditions[$targetKey] = $newCond
        }

        $newSkin[$propName] = $newConditions
        continue
    }

    $newSkin[$propName] = $propVal
}

Write-Host "----------------------------------------"
Write-Host "SpaceTheme for Steam 汉化统计:"
Write-Host "  本次新汉化选项 : $translatedNow 项"
Write-Host "  已汉化保留选项 : $alreadyTranslated 项"
Write-Host "  未收录新增选项 : $($missingConditions.Count) 项"

if ($missingTabs.Count -gt 0) {
    Write-Host "  未收录分页 (tab): $($missingTabs -join ', ')" -ForegroundColor Yellow
}
if ($missingSections.Count -gt 0) {
    Write-Host "  未收录分组 (section): $($missingSections -join ', ')" -ForegroundColor Yellow
}
if ($missingConditions.Count -gt 0) {
    Write-Host "  未收录选项列表:" -ForegroundColor Yellow
    foreach ($m in $missingConditions) {
        Write-Host "    - $m" -ForegroundColor Yellow
    }
    Write-Host "  提示: 请将上述新增键补充到 i18n\zh-CN.json 后重新运行本脚本。" -ForegroundColor Yellow
}
Write-Host "----------------------------------------"

if ($CheckOnly) {
    Write-Host "[SpaceTheme 汉化] CheckOnly 模式结束，未修改任何文件。" -ForegroundColor Cyan
    exit 0
}

$outJson = ($newSkin | ConvertTo-Json -Depth 20) `
    -replace '\\u0027', "'" `
    -replace '\\u0026', '&' `
    -replace '\\u003c', '<' `
    -replace '\\u003e', '>'

# 写盘前验证生成内容为合法 JSON
$null = $outJson | ConvertFrom-Json

Write-Utf8Text -Path $SkinPath -Content $outJson
Write-Host "[SpaceTheme 汉化] 已成功写入汉化版 skin.json (UTF-8 无 BOM)。" -ForegroundColor Green
