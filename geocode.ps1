# 주소 -> 좌표 변환 (카카오 로컬 API)
# 사용: 이 폴더에 kakao_key.txt (REST API 키 한 줄) 를 두고
#   powershell -ExecutionPolicy Bypass -File geocode.ps1
# 결과: geocache.json (캐시, 다시 실행해도 이미 찾은 주소는 API 호출 안 함)
#       db\roster_c*.json (페이지 db에 올릴 명단 조각), db\config_start.json
#       fails.csv (좌표를 못 찾은 주소 목록)

$ErrorActionPreference = 'Stop'
$dir = $PSScriptRoot
$key = (Get-Content "$dir\kakao_key.txt" -Raw -Encoding UTF8).Trim()
$utf8 = New-Object System.Text.UTF8Encoding $false
$cachePath = "$dir\geocache.json"
$cache = @{}
if (Test-Path $cachePath) {
  $j = [IO.File]::ReadAllText($cachePath, $utf8) | ConvertFrom-Json
  foreach ($pr in $j.PSObject.Properties) { $cache[$pr.Name] = $pr.Value }
}

# 출발지 주소는 공개 저장소에 안 올리려고 start_address.txt(한 줄, git 제외)에서 읽는다
$START = (Get-Content "$dir\start_address.txt" -Raw -Encoding UTF8).Trim()
$regionTown = @{ '남사'='남사읍'; '모현'='모현읍'; '백암'='백암면'; '양지'='양지면'; '원삼'='원삼면'; '이동'='이동읍'; '포곡'='포곡읍' }

function Get-Norm($a, $reg) {
  if (-not $a) { return $null }
  $a = $a -replace '\(.*?\)', ''
  $a = ($a -split ',')[0]
  $a = ($a.Trim() -replace '\s+', ' ')
  if (-not $a) { return $null }
  $a = $a -replace '^서울시 ', '서울 '
  $t = ($a -split ' ')[0]
  if ($t -match '^(백암면|원삼면|남사읍|모현읍|이동읍|포곡읍|양지면)$') { $a = "경기도 용인시 처인구 $a" }
  elseif ($t -match '^(처인구|기흥구|수지구)$') { $a = "경기도 용인시 $a" }
  elseif ($t -match '^(미양면|일죽면)$') { $a = "경기도 안성시 $a" }
  elseif ($t -match '리$' -and $regionTown.ContainsKey($reg)) { $a = "경기도 용인시 처인구 $($regionTown[$reg]) $a" }
  elseif ($t -match '동$') { $a = "경기도 용인시 $a" }
  $short = $a
  $m = [regex]::Match($a, '^(.*?(?:로|길)\s?\d+(?:-\d+)?)(?![\d-]|번길|길)')
  if ($m.Success) { $short = $m.Groups[1].Value }
  else {
    $m = [regex]::Match($a, '^(.*?(?:동|리|가)\s(?:산\s?)?\d+(?:-\d+)?)')
    if ($m.Success) { $short = $m.Groups[1].Value }
  }
  return @{ full = $a; short = $short.Trim() }
}

function Invoke-Kakao($kind, $q) {
  $u = "https://dapi.kakao.com/v2/local/search/$kind.json?size=1&query=" + [uri]::EscapeDataString($q)
  $r = Invoke-WebRequest -Uri $u -Headers @{ Authorization = "KakaoAK $key" } -UseBasicParsing
  $ms = New-Object IO.MemoryStream; $r.RawContentStream.CopyTo($ms)
  $txt = $utf8.GetString($ms.ToArray()) | ConvertFrom-Json
  Start-Sleep -Milliseconds 60
  if ($txt.documents.Count -gt 0) {
    $d = $txt.documents[0]
    $nm = $d.address_name
    if ($kind -eq 'keyword') {
      $num = ($q -split ' ')[-1]
      if (("$($d.address_name) $($d.road_address_name)" -split ' ') -notcontains $num) { return $null }
      $nm = "$($d.place_name) ($($d.address_name))"
    }
    return @{ y = [math]::Round([double]$d.y, 6); x = [math]::Round([double]$d.x, 6); addr = $nm; how = $kind }
  }
  return $null
}

function Get-Geo($n) {
  if (-not $n) { return $null }
  $k = $n.short
  if (-not $cache.ContainsKey($k)) {
    $g = Invoke-Kakao 'address' $n.short
    if (-not $g -and $n.full -ne $n.short) { $g = Invoke-Kakao 'address' $n.full }
    if (-not $g) { $g = Invoke-Kakao 'keyword' $n.short }
    # 번지 부번 제거 (757-87 -> 757)
    if (-not $g -and $n.short -match '^(.*\s(?:산\s?)?\d+)-\d+$') {
      $g = Invoke-Kakao 'address' $Matches[1]; if ($g) { $g.ap = 1 }
    }
    # 마을(리/동) 또는 도로 단위 중심 좌표 (대략)
    if (-not $g) {
      $m2 = [regex]::Match($n.short, '^(.*?\S(?:리|동))\s')
      if (-not $m2.Success) { $m2 = [regex]::Match($n.short, '^(.*?\S(?:읍|면)\s\S+(?:로|길))') }
      if ($m2.Success) { $g = Invoke-Kakao 'address' $m2.Groups[1].Value; if ($g) { $g.ap = 1 } }
    }
    if (-not $g) { $g = @{ fail = $true } }
    $cache[$k] = $g
  }
  $c = $cache[$k]
  if ($c.fail) { return $null }
  return $c
}

$people = Import-Csv "$dir\people.csv" -Encoding UTF8
$out = New-Object System.Collections.ArrayList
$fails = New-Object System.Collections.ArrayList
$i = 0
foreach ($p in $people) {
  $i++
  Write-Progress -Activity '좌표 변환' -Status "$i / $($people.Count)" -PercentComplete ($i * 100 / $people.Count)
  $o = [ordered]@{ i = $i; n = $p.성명; p = $p.전화; r = $p.원소속; k = $p.축종; f = $p.농장대표 }
  foreach ($w in @(@('h', $p.집주소), @('m', $p.농장주소))) {
    $raw = ($w[1] + '').Trim()
    if (-not $raw) { continue }
    $nrm = Get-Norm $raw $p.원소속
    $g = Get-Geo $nrm
    $e = [ordered]@{ a = $raw }
    if ($nrm.full -notmatch '용인') { $e.out = 1 }   # 용인 밖 주소
    if ($g) { $e.y = $g.y; $e.x = $g.x; $e.g = $g.addr; if ($g.ap) { $e.ap = 1 } }
    else { [void]$fails.Add([pscustomobject]@{ 순번 = $i; 성명 = $p.성명; 구분 = $(if ($w[0] -eq 'h') { '집' } else { '농장' }); 주소 = $raw; 검색어 = $nrm.short }) }
    $o[$w[0]] = $e
  }
  # 집·농장 모두 용인 밖이면 방문 대상에서 제외
  if (-not (@($o.h, $o.m) | ? { $_ -and -not $_.out })) { $o.ex = 1 }
  [void]$out.Add($o)
}

$sg = Get-Geo @{ full = $START; short = $START }
[IO.File]::WriteAllText($cachePath, ($cache | ConvertTo-Json -Depth 5), $utf8)

New-Item -ItemType Directory -Force "$dir\db" | Out-Null
Get-ChildItem "$dir\db" -Filter 'roster_c*.json' | Remove-Item -Confirm:$false
$size = 110; $c = 0
for ($s = 0; $s -lt $out.Count; $s += $size) {
  $chunk = $out[$s..([math]::Min($s + $size, $out.Count) - 1)]
  $doc = @{ people = @($chunk) } | ConvertTo-Json -Depth 6 -Compress
  [IO.File]::WriteAllText("$dir\db\roster_c$c.json", $doc, $utf8); $c++
}
$st = [ordered]@{ label = (($START -split ' ') | Select-Object -Last 2) -join ' ';y = $sg.y; x = $sg.x; g = $sg.addr }
[IO.File]::WriteAllText("$dir\db\config_start.json", ($st | ConvertTo-Json -Compress), $utf8)
$fails | Export-Csv "$dir\fails.csv" -NoTypeInformation -Encoding UTF8

"명단 $($out.Count)명, 조각 $c 개, 좌표 실패 $($fails.Count)건"
"출발지: $($sg.addr) ($($sg.y), $($sg.x))"
