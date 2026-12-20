# 암호로 잠근 정적 사이트(docs 폴더)를 만든다. GitHub Pages에 그대로 올리는 용도.
# 사람 정보(db\roster_*.json)와 도로망(graph.json)은 암호로 암호화해 data.bin 하나로 만든다.
# 사용: powershell -File build_site.ps1            (암호는 site_password.txt에서 읽음)
#       powershell -File build_site.ps1 -Password 새암호   (암호를 바꿀 때: 파일도 갱신)
param([string]$Password)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$out = Join-Path $root 'docs'
$pwFile = Join-Path $root 'site_password.txt'
if ($Password) { [IO.File]::WriteAllText($pwFile, $Password) } elseif (Test-Path $pwFile) { $Password = ([IO.File]::ReadAllText($pwFile)).Trim() } else { throw 'site_password.txt가 없어요. -Password 로 암호를 주세요.' }
if ($Password.Length -lt 6) { throw '암호는 6자 이상으로 해주세요.' }  # 사용자 결정(2026-12-20): 6자리 숫자 허용, 위험 안내함
New-Item -ItemType Directory -Force $out | Out-Null
$utf8 = New-Object Text.UTF8Encoding $false

# 1) 평문 묶음 JSON
$roster = (0..9 | ForEach-Object { Join-Path $root "db\roster_c$_.json" } | Where-Object { Test-Path $_ } | ForEach-Object { [IO.File]::ReadAllText($_, $utf8).Trim() }) -join ','
$start = [IO.File]::ReadAllText((Join-Path $root 'db\config_start.json'), $utf8).Trim()
$graph = [IO.File]::ReadAllText((Join-Path $root 'graph.json'), $utf8).Trim()
$plain = $utf8.GetBytes('{"roster":[' + $roster + '],"start":' + $start + ',"graph":' + $graph + '}')

# 2) gzip
$ms = New-Object IO.MemoryStream
$gz = New-Object IO.Compression.GZipStream($ms, [IO.Compression.CompressionMode]::Compress)
$gz.Write($plain, 0, $plain.Length); $gz.Close()
$zipped = $ms.ToArray()

# 3) PBKDF2-SHA256 → AES-256-CBC + HMAC-SHA256 (gate.js와 같은 형식, IT 값도 같아야 함)
$IT = 310000
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$salt = New-Object byte[] 16; $rng.GetBytes($salt)
$iv = New-Object byte[] 16; $rng.GetBytes($iv)
$kdf = New-Object Security.Cryptography.Rfc2898DeriveBytes($Password, $salt, $IT, [Security.Cryptography.HashAlgorithmName]::SHA256)
$bits = $kdf.GetBytes(64)
$aes = [Security.Cryptography.Aes]::Create(); $aes.Mode = 'CBC'; $aes.Padding = 'PKCS7'
$aes.Key = $bits[0..31]; $aes.IV = $iv
$ct = $aes.CreateEncryptor().TransformFinalBlock($zipped, 0, $zipped.Length)
$hm = New-Object Security.Cryptography.HMACSHA256 (,[byte[]]$bits[32..63])
$mac = $hm.ComputeHash([byte[]]($iv + $ct))
[IO.File]::WriteAllBytes((Join-Path $out 'data.bin'), [byte[]]($salt + $iv + $mac + $ct))

# 4) 페이지: 원본 index.html에 잠금 층(gate.js)을 끼우고 claude.ai 전용 문구를 바꾼다
$html = [IO.File]::ReadAllText((Join-Path $root 'index.html'), $utf8)
$gate = [IO.File]::ReadAllText((Join-Path $root 'gate.js'), $utf8)
$leaf = '<script src="https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.js"></script>'
if (-not $html.Contains($leaf)) { throw 'leaflet 태그를 못 찾았어요' }
$css = '<style>#gate{position:fixed;inset:0;z-index:9999;background:var(--g);display:grid;place-items:center;padding:24px}#gate form{background:var(--bg);color:var(--ink);border-radius:16px;padding:24px;width:min(360px,100%);display:grid;gap:12px}#gate h1{margin:0;font-size:28px}#gate p{margin:0}#gate input[type=password]{font:inherit;font-size:16px;padding:12px;border:1px solid var(--line);border-radius:10px;background:var(--bg);color:var(--ink)}#gate label{display:flex;gap:8px;align-items:center}#gate button{font:inherit;font-weight:700;min-height:48px;border:0;border-radius:10px;background:var(--acc);color:#fff}#gmsg{min-height:1.5em;color:var(--ab)}</style>'
$html = $html.Replace($leaf, "<script>`n$gate`n</script>`n$leaf")
$html = $html.Replace('</head>', "<meta name=`"robots`" content=`"noindex,nofollow`">`n$css`n</head>")
$html = [regex]::Replace($html, '<meta name="claude:search"[^>]*>\s*', '')
$html = $html.Replace('저장소에 연결하는 중이에요. claude.ai에 로그인한 상태에서 열어주세요.', '암호를 입력하면 열려요.')
$html = $html.Replace('저장소를 쓸 수 없어요. claude.ai에 로그인한 상태에서 열어주세요.', '저장소를 쓸 수 없어요.')
$backup = @'
    <div class="card"><b>방문 기록 백업</b>
      <p class="mut">방문 기록은 이 기기(브라우저)에만 저장돼요. 휴대폰을 바꾸거나 다른 기기에서 이어 쓰려면 파일로 내보낸 뒤 그 기기에서 가져오세요.</p>
      <div class="row"><button type="button" class="btn sm" onclick="vrBackup()">기록 내보내기</button>
      <label class="btn sm">기록 가져오기<input type="file" accept=".json,application/json" hidden onchange="this.files[0]&&vrRestore(this.files[0])"></label>
      <button type="button" class="btn sm" onclick="vrLock()">잠그기 (암호 다시 묻기)</button></div></div>
  </section>
</main>
'@
$endSet = "  </section>`n</main>"
if (-not $html.Contains($endSet)) { $endSet = "  </section>`r`n</main>" }
if (-not $html.Contains($endSet)) { throw '설정 섹션 끝을 못 찾았어요' }
$html = $html.Replace($endSet, $backup.TrimEnd())
[IO.File]::WriteAllText((Join-Path $out 'index.html'), $html, $utf8)
Copy-Item (Join-Path $root 'basemap.json') $out -Force
[IO.File]::WriteAllText((Join-Path $out '.nojekyll'), '')
"site 완성: data.bin $([math]::Round((Get-Item (Join-Path $out 'data.bin')).Length/1KB)) KB"
