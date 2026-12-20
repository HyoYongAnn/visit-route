# OSM 도로 데이터(g_*.json) -> 페이지 길찾기용 graph.json
# 사용: powershell -ExecutionPolicy Bypass -File build_graph.ps1 -Src <g_*.json 폴더>
param([Parameter(Mandatory=$true)][string]$Src)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Web.Extensions
$cs = @'
using System; using System.Collections.Generic; using System.IO; using System.Text; using System.Linq;
using System.Web.Script.Serialization; using System.Globalization;
public static class GraphBuilder {
  static string CLS = "mpstuzk"; // motorway/trunk, primary, secondary, tertiary, unclassified, residential, track
  static int Cls(string hw) {
    switch (hw) {
      case "motorway": case "motorway_link": case "trunk": case "trunk_link": return 0;
      case "primary": case "primary_link": return 1;
      case "secondary": case "secondary_link": return 2;
      case "tertiary": case "tertiary_link": return 3;
      case "unclassified": return 4;
      case "residential": case "living_street": return 5;
      case "track": return 6;
    } return -1;
  }
  class Way { public int c; public int ow; public long[] nd; }
  class Edge { public int a, b, c, ow; public double len; public List<double[]> pts; }
  static double Hav(double[] p, double[] q) {
    double r = Math.PI / 180, dy = (q[0]-p[0])*r, dx = (q[1]-p[1])*r;
    double h = Math.Sin(dy/2)*Math.Sin(dy/2) + Math.Cos(p[0]*r)*Math.Cos(q[0]*r)*Math.Sin(dx/2)*Math.Sin(dx/2);
    return 2*6371000*Math.Asin(Math.Sqrt(h));
  }
  static void DP(List<double[]> p, int i, int j, double tol, bool[] keep) {
    if (j <= i + 1) return;
    double ky = Math.Cos(p[i][0]*Math.PI/180), best = -1; int bi = -1;
    double ax = p[i][1]*ky, ay = p[i][0], bx = p[j][1]*ky, by = p[j][0], dx = bx-ax, dy = by-ay, L2 = dx*dx+dy*dy;
    for (int k = i+1; k < j; k++) {
      double px = p[k][1]*ky, py = p[k][0], t = L2 > 0 ? ((px-ax)*dx+(py-ay)*dy)/L2 : 0; t = Math.Max(0, Math.Min(1, t));
      double ex = ax+t*dx-px, ey = ay+t*dy-py, d = Math.Sqrt(ex*ex+ey*ey);
      if (d > best) { best = d; bi = k; }
    }
    if (best > tol) { keep[bi] = true; DP(p, i, bi, tol, keep); DP(p, bi, j, tol, keep); }
  }
  public static string Build(string[] files, string outPath, double[] stops, double nearM) {
    var ser = new JavaScriptSerializer(); ser.MaxJsonLength = int.MaxValue;
    var nodes = new Dictionary<long, double[]>(); var ways = new Dictionary<long, Way>();
    foreach (var f in files) {
      var root = (Dictionary<string, object>)ser.DeserializeObject(File.ReadAllText(f, Encoding.UTF8));
      foreach (Dictionary<string, object> e in (object[])root["elements"]) {
        string type = (string)e["type"]; long id = Convert.ToInt64(e["id"]);
        if (type == "node") { nodes[id] = new[] { Convert.ToDouble(e["lat"]), Convert.ToDouble(e["lon"]) }; continue; }
        if (type != "way" || ways.ContainsKey(id) || !e.ContainsKey("tags")) continue;
        var tags = (Dictionary<string, object>)e["tags"];
        string hw = tags.ContainsKey("highway") ? (string)tags["highway"] : ""; int c = Cls(hw); if (c < 0) continue;
        if (tags.ContainsKey("access") && ((string)tags["access"] == "no" || (string)tags["access"] == "private")) continue;
        int ow = 0;
        if (tags.ContainsKey("oneway")) { var o = (string)tags["oneway"]; if (o == "yes" || o == "1" || o == "true") ow = 1; else if (o == "-1" || o == "reverse") ow = -1; }
        else if (hw == "motorway" || hw == "motorway_link") ow = 1;
        if (ow == 0 && tags.ContainsKey("junction") && (string)tags["junction"] == "roundabout") ow = 1;
        var nds = (object[])e["nodes"]; var arr = new long[nds.Length];
        for (int i = 0; i < nds.Length; i++) arr[i] = Convert.ToInt64(nds[i]);
        ways[id] = new Way { c = c, ow = ow, nd = arr };
      }
    }
    // 방문지 근처(nearM) 밖의 마을길·농로는 버림 (용량 줄이기)
    var near = new HashSet<long>();
    double cy = 0.0090 * nearM / 1000, cx = cy / Math.Cos(37.2 * Math.PI / 180);
    for (int i = 0; i < stops.Length; i += 2) {
      long gy = (long)Math.Floor(stops[i] / cy), gx = (long)Math.Floor(stops[i+1] / cx);
      for (long a = -1; a <= 1; a++) for (long b = -1; b <= 1; b++) near.Add((gy+a) * 1000000L + gx + b);
    }
    Func<double[], bool> isNear = p => near.Contains((long)Math.Floor(p[0]/cy) * 1000000L + (long)Math.Floor(p[1]/cx));
    var use = new Dictionary<long, int>();
    var kept = new List<Way>();
    foreach (var w in ways.Values) {
      if (w.nd.Any(n => !nodes.ContainsKey(n))) continue;
      if (w.c >= 5 && !w.nd.Any(n => isNear(nodes[n]))) continue;
      kept.Add(w);
      for (int i = 0; i < w.nd.Length; i++) { int u; use.TryGetValue(w.nd[i], out u); use[w.nd[i]] = u + ((i == 0 || i == w.nd.Length-1) ? 2 : 1); }
    }
    var vid = new Dictionary<long, int>(); var vlist = new List<double[]>(); var edges = new List<Edge>();
    Func<long, int> V = n => { int x; if (!vid.TryGetValue(n, out x)) { x = vlist.Count; vid[n] = x; vlist.Add(nodes[n]); } return x; };
    foreach (var w in kept) {
      int s = 0;
      for (int i = 1; i < w.nd.Length; i++) {
        if (i < w.nd.Length-1 && use[w.nd[i]] < 2) continue;
        var pts = new List<double[]>(); double len = 0;
        for (int k = s; k <= i; k++) { pts.Add(nodes[w.nd[k]]); if (k > s) len += Hav(nodes[w.nd[k-1]], nodes[w.nd[k]]); }
        int a = V(w.nd[s]), b = V(w.nd[i]);
        if (a != b || len > 30) edges.Add(new Edge { a = a, b = b, c = w.c, ow = w.ow, len = len, pts = pts });
        s = i;
      }
    }
    // 가장 큰 연결 덩어리만 남김
    int nv = vlist.Count; var par = new int[nv]; for (int i = 0; i < nv; i++) par[i] = i;
    Func<int, int> find = null; find = x => { while (par[x] != x) { par[x] = par[par[x]]; x = par[x]; } return x; };
    foreach (var e in edges) { int ra = find(e.a), rb = find(e.b); if (ra != rb) par[ra] = rb; }
    var size = new Dictionary<int, int>(); for (int i = 0; i < nv; i++) { int r = find(i); int z; size.TryGetValue(r, out z); size[r] = z + 1; }
    int big = size.OrderByDescending(kv => kv.Value).First().Key;
    var nid = new int[nv]; int cnt = 0; for (int i = 0; i < nv; i++) nid[i] = find(i) == big ? cnt++ : -1;
    var inv = CultureInfo.InvariantCulture; var sb = new StringBuilder();
    sb.Append("{\"cls\":\"").Append(CLS).Append("\",\"v\":[");
    bool first = true; var vi = new int[nv * 2];
    for (int i = 0; i < nv; i++) { if (nid[i] < 0) continue;
      vi[i*2] = (int)Math.Round(vlist[i][0] * 1e5); vi[i*2+1] = (int)Math.Round(vlist[i][1] * 1e5);
      if (!first) sb.Append(','); first = false; sb.Append(vi[i*2]).Append(',').Append(vi[i*2+1]); }
    sb.Append("],\"e\":["); first = true; var gsb = new StringBuilder(); bool gfirst = true; int ne = 0, gp = 0;
    foreach (var e in edges) {
      if (nid[e.a] < 0) continue; ne++;
      if (!first) sb.Append(','); first = false;
      sb.Append(nid[e.a]).Append(',').Append(nid[e.b]).Append(',').Append((int)Math.Round(e.len)).Append(',').Append(e.c * 4 + e.ow + 1);
      var keep = new bool[e.pts.Count]; DP(e.pts, 0, e.pts.Count-1, 0.00004, keep);
      if (!gfirst) gsb.Append(','); gfirst = false; gsb.Append('[');
      int py = vi[e.a*2], px = vi[e.a*2+1]; bool f2 = true;
      for (int k = 1; k < e.pts.Count-1; k++) { if (!keep[k]) continue; gp++;
        int y = (int)Math.Round(e.pts[k][0]*1e5), x = (int)Math.Round(e.pts[k][1]*1e5);
        if (!f2) gsb.Append(','); f2 = false; gsb.Append(y-py).Append(',').Append(x-px); py = y; px = x; }
      gsb.Append(']');
    }
    sb.Append("],\"g\":[").Append(gsb).Append("]}");
    File.WriteAllText(outPath, sb.ToString(), new UTF8Encoding(false));
    return string.Format("nodes {0}, ways {1}->{2}, vertices {3}/{4}, edges {5}, geom pts {6}", nodes.Count, ways.Count, kept.Count, cnt, nv, ne, gp);
  }
}
'@
Add-Type -TypeDefinition $cs -ReferencedAssemblies System.Web.Extensions, System.Core
$dir = $PSScriptRoot; $u = New-Object Text.UTF8Encoding $false
# 방문지 좌표 (근처 농로만 남기는 데 씀)
$st = New-Object System.Collections.Generic.List[double]
Get-ChildItem "$dir\db\roster_c*.json" | % { ([IO.File]::ReadAllText($_.FullName, $u) | ConvertFrom-Json).people } | % {
  foreach ($e in @($_.h, $_.m)) { if ($e -and $e.y) { $st.Add([double]$e.y); $st.Add([double]$e.x) } } }
$s0 = ([IO.File]::ReadAllText("$dir\db\config_start.json", $u) | ConvertFrom-Json); $st.Add([double]$s0.y); $st.Add([double]$s0.x)
$files = @(Get-ChildItem $Src -Filter 'g_*.json' | % FullName)
[GraphBuilder]::Build($files, "$dir\graph.json", $st.ToArray(), 1500)
"graph.json: $([math]::Round((Get-Item "$dir\graph.json").Length/1MB,2)) MB"
