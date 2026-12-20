# 방문 경로 (용인 방문 일정·길찾기 웹앱)

명단에 있는 약 530명의 집이나 농장을 여러 날에 걸쳐 차로 방문할 때 쓰는 휴대폰용 웹 페이지.
- 날마다 근무시간 안에 돌 수 있는 방문지와 순서를 실제 도로 기준으로 짜 준다.
- 방문한 곳(완료)은 이후 경로에서 빠진다.
- 길안내는 네이버 지도로 넘긴다.

- 사이트: https://hyoyongann.github.io/visit-route/ (GitHub Pages, `docs/` 폴더, 암호로 잠금)
- 저장소: https://github.com/HyoYongAnn/visit-route (**공개 저장소**)
- 사용자와는 한국어로 대화한다.

## 절대 규칙: 개인정보

이 저장소는 공개다. 이름, 전화번호, 주소, 좌표, 암호, API 키는 절대 커밋하지 않는다.
- `.gitignore`는 허용 목록 방식이다. 새 파일을 올리려면 거기에 직접 추가해야 한다. 추가하기 전에 개인정보가 없는지 확인한다.
- 아래 파일은 저장소에 없다. 원본 PC의 OneDrive 폴더(`Desktop\방문경로`)에만 있다.
  - `people.csv`: 원본 엑셀(`명단 주소록_*.xlsx`, 시트 `명단532_수정`)에서 뽑은 명단
  - `geocache.json`: 주소 → 좌표 캐시
  - `db/roster_c*.json`, `db/config_start.json`: 페이지가 쓰는 명단 조각과 출발지
  - `graph.json`: 도로망. 방문지 근처 골목만 남겨서 위치가 드러나므로 암호화본에만 넣는다.
  - `kakao_key.txt`: 카카오 REST 키
  - `site_password.txt`: 사이트 암호
  - `start_address.txt`: 출발·귀환 지점 주소
- 카카오 API에는 주소만 보낸다. 이름과 전화는 보내지 않는다(사용자 결정). 네이버 길찾기 링크에도 주소만 넣는다.
- 위 파일이 없는 PC에서는 페이지 코드는 고칠 수 있다. 하지만 `data.bin`을 다시 만들 수는 없다. 그럴 때는 원본 PC에서 OneDrive로 받아오라고 안내한다.

## 구조

| 파일 | 역할 |
|---|---|
| `index.html` | 앱 본체(원본). 탭 4개: 오늘 / 지도 / 명단 / 설정. Leaflet 1.9.4(cdnjs). 저장소 API로는 `window.claude.use('db')` 형태를 쓴다(처음에 claude.ai 아티팩트로 만들어서). |
| `gate.js` | 사이트용 대체 층. 암호를 입력받아 `data.bin`을 복호화한다. `window.claude.use('db')`를 localStorage로 흉내 낸다. `fetch('graph.json')`은 복호화한 도로망으로 돌려준다. 설정 탭의 기록 백업·가져오기·잠그기 함수(`vrBackup`/`vrRestore`/`vrLock`)도 여기 있다. |
| `build_site.ps1` | `index.html` + `gate.js` → `docs/index.html`. 명단·출발지·도로망을 묶어 `docs/data.bin`으로 암호화하고 `basemap.json`을 복사한다. |
| `geocode.ps1` | `people.csv` → 카카오 로컬 API로 좌표 변환 → `db/roster_c*.json`, `db/config_start.json`, `fails.csv` |
| `build_graph.ps1` | OSM Overpass로 받은 `g_*.json` → `graph.json`. C#을 Add-Type으로 컴파일해서 돌린다. 다운로드 스크립트는 저장소에 없다. Overpass에서 highway 도로를 타일로 나눠 받았다. |
| `basemap.json` | 지도 바탕(저수지·하천 면, 지명). 공개 OSM 데이터. |
| `docs/` | 배포본(Pages가 이 폴더를 서비스). `build_site.ps1`이 만든다. 직접 고치지 않는다. |

### data.bin 형식 (`gate.js`와 `build_site.ps1`이 일치해야 함)
- 구조: `[salt 16][iv 16][HMAC-SHA256 32][AES-256-CBC(gzip(JSON))]`
- 키: PBKDF2-SHA256(암호, salt, 310000회)로 64바이트를 만든다. 앞 32바이트는 AES 키, 뒤 32바이트는 HMAC 키.
- 평문 JSON: `{"roster":[{people:[...]}, ...], "start":{label,y,x,g}, "graph":{...}}`
- 명단 한 명: `{i, n(이름), p(전화), r(소속), k(축종), f(농장대표), h:{a,y,x,g,ap,out}(집), m:{...}(농장), ex}`
  - `ap=1`: 좌표가 대략적(번지 일부나 마을 중심)
  - `out=1`: 그 주소가 용인 밖
  - `ex=1`: 집과 농장 모두 용인 밖이라 대상에서 제외

### 저장 데이터 (localStorage, 키 앞에 `vr1:`)
- `visits/p{i}` = `{s:'todo'|'done'|'absent', d:날짜, m:메모, t:'h'|'m'(집/농장 선택), n:부재횟수}`
- `plans/{YYYY-MM-DD}` = `{date, stops:[{k,y,x,a,w,ap,r,ids}], at}`
- `config/settings` = 설정값
- `vr1key`: "이 기기에서 기억"을 켰을 때 저장한 파생 키
- 기록은 **기기마다 따로** 저장된다. 기기 간 이동은 설정 탭의 내보내기·가져오기로 한다.

## 경로 짜는 방법 (index.html)
1. **후보 고르기**
   - 완료한 사람과 오늘 부재인 사람은 뺀다.
   - 같은 좌표(소수 4자리)에 있는 사람은 한 방문지로 묶는다.
   - 출발지에서 `farKm`(기본 50km)보다 먼 곳은 원거리 목록으로 따로 둔다.
2. **오늘 갈 곳 고르기**: `buildPlan`
   - 남은 곳 중 가장 먼 곳(설정에 따라 가장 가까운 곳)을 기준점으로 잡는다.
   - 기준점에서 가까운 순서로 후보를 하나씩, 경로가 가장 덜 늘어나는 자리에 끼워 넣는다.
   - 시간 예산을 넘는 후보는 건너뛴다. 8번 연속 넘치면 멈춘다.
   - 이 단계는 직선거리 × 보정계수(1.35) ÷ 시속 35km로 어림한다.
3. **도로로 순서 다듬기**: `roadOrder`, `roadMatrix`, `twoOptIdx`
   - 각 방문지를 가장 가까운 비고속도로 정점에 붙인다(`snap`).
   - 다익스트라로 방문지 사이의 도로 시간 행렬을 만든다.
   - 2-opt로 순서를 개선한다.
   - 도로 종류별 속도(`SPD`)는 [80,55,50,45,35,25,15]km/h이고, 클래스 문자열 "mpstuzk"와 순서가 같다.
   - 방문지에서 도로까지의 연결 구간은 직선 × 1.3을 시속 15km로 계산한다.
4. **시간 맞추기**: 도로 기준으로 8시간을 넘거나 남으면 어림 예산을 늘리거나 줄여서 2단계부터 다시 한다(최대 6회). 그 안에서 가장 좋은 안을 쓰고, 그래도 안 되면 일부를 뺀다.
5. **네이버로 넘기기**
   - 다음 6곳 한 번에: `https://map.naver.com/p/directions/{x,y,이름,,}/{도착}/{경유:경유...}/car` (경유는 최대 5곳)
   - 방문지 하나: `https://m.map.naver.com/route.nhn?...` (이 링크는 경유지를 무시한다)
   - `nmap://` 앱 링크는 claude.ai 안에서 막혀서 쓰지 않았다. 카카오내비는 URL 방식이 없어서(SDK만 지원) 포기했다.

## 작업 방법 (Windows, PowerShell 5.1)
- Python과 Node는 없다. 스크립트는 PowerShell과 C#(Add-Type)으로 짠다.
- 한글이 들어간 .ps1은 **UTF-8 BOM**으로 저장해야 PowerShell 5.1에서 깨지지 않는다.
- 페이지를 고친 뒤 배포하는 순서:
  ```powershell
  powershell -ExecutionPolicy Bypass -File build_site.ps1   # 암호는 site_password.txt
  git add -A; git commit -m "..."; git push
  ```
  Pages 반영까지 1~2분 걸린다.
- 명단이 바뀌었을 때:
  1. 엑셀을 다시 추출해 `people.csv`를 만든다.
  2. `geocode.ps1`을 돌린다.
  3. 필요하면 도로망을 다시 만든다(`build_graph.ps1`).
  4. `build_site.ps1`을 돌린다.
- GitHub CLI는 관리자 권한 없이 쓰는 휴대용 버전이다: `%LOCALAPPDATA%\gh-cli\bin\gh.exe` (계정 HyoYongAnn)
- 테스트
  - 헤드리스 Edge(`C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe`)를 쓴다.
  - `docs/`는 file://로 열면 fetch가 막히므로 로컬 HTTP 서버(PowerShell HttpListener)로 띄운다.
  - PBKDF2는 실제 시간이 걸린다. 그래서 `--virtual-time-budget`를 쓰지 말고, 결과를 서버로 보내 기록하는 식으로 확인한다.

## 사용자가 정한 것 (다시 묻지 말 것)
- 출발·귀환은 백암면의 한 지점(`start_address.txt`). 하루 약 8시간, 자가용, 한 곳당 20분.
- 방문 대상이 집인지 농장인지는 사람마다 다르다. 명단 탭에서 고른다.
- 집과 농장이 모두 용인 밖인 사람은 제외한다(예: 양지 소속인데 안성 미양면에 사는 경우). 한쪽만 용인이면 그쪽만 방문한다.
- 사이트 암호는 숫자 6자리이고 저장소는 공개다. 무차별 대입에 약하다고 안내했지만 사용자가 그대로 쓰기로 했다. 다시 권하지 않는다.
- claude.ai 아티팩트 버전(로그인이 필요해서 사용 중단)도 남아 있다. 지금 쓰는 것은 GitHub Pages 버전이다.
