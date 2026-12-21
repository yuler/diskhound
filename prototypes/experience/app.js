const $ = (id) => document.getElementById(id),
  win = $("window"),
  pop = $("pop"),
  modal = $("modal");
const pages = ["总览", "目录", "清理", "活动"],
  paths = [
    "M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 14h7v7h-7z",
    "M2 6q0-2 2-2h6l2 3h8q2 0 2 2v10H2z",
    "M5 7h14l-1 14H6zM3 7h18M9 7V3h6v4M10 11v6m4-6v6",
    "M2 12h5l3-8 4 16 3-8h5",
    "M12 9a3 3 0 1 0 .01 0M12 2v3m0 14v3M2 12h3m14 0h3M5 5l2 2m10 10 2 2M5 19l2-2M17 7l2-2M12 5a7 7 0 1 0 .01 0",
  ];
const icon = (i) =>
  '<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-linecap="round" stroke-linejoin="round" stroke-width="1.7"><path d="' +
  paths[i] +
  '"/></svg>';
const names = [
  "Xcode DerivedData",
  "Docker",
  "Homebrew Cache",
  "Runner Cache",
  "废纸篓",
  "系统日志",
  "旧项目",
];
const locations = [
  "~/Library/Developer/Xcode/DerivedData",
  "~/Library/Containers/com.docker.docker",
  "~/Library/Caches/Homebrew",
  "~/actions-runner/_work",
  "~/.Trash",
  "/Library/Logs",
  "~/Projects/archive",
];
const base = [32.1, 21.6, 5.4, 12.8, 1.2, null, null],
  growth = [12.4, 6.2, 1.1, -2.7, 0.3, null, null];
const times = ["1 小时", "24 小时", "7 天", "30 天"],
  scales = [0.18, 1, 1.25, 1.5];
let level,
  free,
  sizes,
  page,
  range,
  focusDir,
  filter,
  sort,
  picked,
  events,
  done,
  selection,
  running,
  scanner,
  variant,
  query,
  collapsed,
  kind;
const money = (n) => n.toFixed(1) + " GB",
  signed = (n) => (n > 0 ? "+" : "") + money(n);
const tabs = (items, index, fn) =>
  '<div class="tabs">' +
  items
    .map(
      (x, i) =>
        `<button class="${index === i ? "on" : ""}" onclick="${fn}(${i})">${x}</button>`,
    )
    .join("") +
  "</div>";
const setRange = (i) => {
  range = i;
  selection = null;
  render();
};
function go(i) {
  if (i !== 0) selection = null;
  page = i;
  pop.innerHTML = "";
  focusDir = -1;
  filter = 0;
  query = "";
  kind = 0;
  render();
}
function reset(n) {
  clearInterval(running);
  clearTimeout(scanner);
  running = scanner = null;
  win.className = "";
  level = [0, 1, 2].includes(+n) ? +n : 1;
  $("scenario").value = level;
  free = [128.4, 42.3, 8.2][level];
  sizes = [...base];
  range = 1;
  sort = 0;
  collapsed = false;
  result = "";
  done = [];
  picked = new Set();
  selection = null;
  events = level
    ? [
        [1, "14:20", "Xcode 增长异常", "+12.4 GB"],
        [
          2,
          "13:56",
          level === 2 ? "已触及警戒线" : "可用空间低于 50 GB",
          money(free),
        ],
      ]
    : [[2, "12:22", "可用空间恢复正常", "128.4 GB"]];
  variant = new URLSearchParams(location.search).get("variant") || "A";
  if (!["A", "B", "C"].includes(variant)) variant = "A";
  $("variant").textContent = { A: "A　总览", B: "B　菜单栏", C: "C　目录" }[
    variant
  ];
  go(variant === "C" ? 1 : 0);
  if (variant === "B") openTray();
}
function cycle(d) {
  let v = "ABC"[("ABC".indexOf(variant) + d + 3) % 3];
  location.search = "?variant=" + v + "&level=" + level;
}
function render() {
  let status = free < 10 ? 2 : free < 50 ? 1 : 0;
  document.body.style.setProperty(
    "--tone",
    ["#078462", "#c36b00", "#cc3838"][status],
  );
  $("tray").textContent = "◔  " + money(free) + "　⌁";
  win.classList.toggle("wide", collapsed);
  win.innerHTML = `<nav><div class="lights"></div><div class="brand"><img src="../../design/app-icon.png" alt=""> <b>Diskhound</b></div>
 ${pages.map((p, i) => `<button title="${p}" class="${page === i ? "on" : ""}" onclick="go(${i})">${icon(i)}<span>${p}</span><kbd>⌘${i + 1}</kbd></button>`).join("")}
 <button class="bottom" style="margin-top:auto" onclick="settings()">${icon(4)}<span>设置</span><kbd>⌘,</kbd></button></nav>
 <main><header><button title="切换侧边栏" onclick="collapsed=!collapsed;render()">◫</button><b>${pages[page]}</b><small>Macintosh HD</small>
 <small class="push">${scanner ? "正在扫描…" : "刚刚更新"}</small><button class="outline" onclick="scan()" ${scanner ? "disabled" : ""}>↻　扫描</button></header>
 <article>${[overview, explorer, cleanups, activity][page]()}</article></main>`;
  if (!page) chart();
  if (page === 1) renderDirs();
}
function metric(short = false) {
  let used = Math.round(100 - free / 5.12);
  return `<div class="metric"><div class="ring" style="--used:${used}%"><div>${used}%</div></div><div><small>可用空间</small><h1>${money(free)}</h1><small>共 512 GB　·　警戒线 10 GB</small></div>${short ? "" : `<div class="note"><b class="tone">${summary()}</b><br><small>${done.length ? "已记录清理结果" : level ? "Xcode 是增长最多的监控目录" : "过去 24 小时未发现异常"}</small></div>`}</div>`;
}
const summary = () =>
  free < 10 ? "空间已低于警戒线" : free < 50 ? "可用空间偏低" : "磁盘状态良好";
function overview() {
  return (
    metric() +
    `<div class="flex"><h2>可用空间趋势</h2><small id="change"></small><div class="push">${tabs(times, range, "setRange")}</div></div>
 <div id="plot" title="拖动选择时间范围"></div><div class="flex"><h2>目录变化</h2><small id="period"></small><button class="push blue" onclick="go(1)">查看全部 ›</button></div><div id="rank"></div>`
  );
}
function at(i) {
  return level
    ? [
        0, 0.02, 0.03, 0.04, 0.06, 0.07, 0.09, 0.1, 0.13, 0.14, 0.55, 0.58, 0.6,
        0.63, 0.65, 0.67, 0.69, 0.7, 0.72, 0.94, 0.96, 0.97, 0.98, 0.99, 1,
      ][i]
    : i / 24;
}
const delta = (i) =>
  done.includes(i)
    ? 0
    : growth[i] *
      (level ? 1 : 0.04) *
      scales[range] *
      (selection ? at(selection[1]) - at(selection[0]) : 1);
function rank() {
  $("period").innerHTML = selection
    ? `<button class="blue" onclick="setRange(range)">已选 ${stamp(selection[0])} – ${stamp(selection[1])} ×</button>`
    : times[range] + "　·　拖动图表比较";
  $("rank").innerHTML = rows(
    [0, 1, 2, 3, 4].sort((a, b) => delta(b) - delta(a)).slice(0, 3),
  );
}
const stamp = (i) =>
  i === 24
    ? "现在"
    : range === 0
      ? 60 - Math.round(i * 2.5) + " 分前"
      : range === 1
        ? 24 - i + " 小时前"
        : (((24 - i) * [0, 0, 7, 30][range]) / 24).toFixed(1) + " 天前";
function chart() {
  let plot = $("plot"),
    loss = (level ? 18.2 : 0.7) * scales[range],
    gain = free - [128.4, 42.3, 8.2][level];
  let values = Array.from({ length: 25 }, (_, i) =>
    i === 24
      ? free
      : free - gain + loss * (1 - at(i)) + Math.sin(i * 2) * loss * 0.012,
  );
  let min = Math.min(...values),
    span = Math.max(...values) - min;
  let pts = values.map((v, i) => [i * 25, 15 + 110 * (1 - (v - min) / span)]);
  $("change").textContent = signed(free - values[0]);
  plot.innerHTML = `<svg viewBox="0 0 600 140" preserveAspectRatio="none"><defs><linearGradient id="fill" x2="0" y2="1"><stop stop-color="#2288ed" stop-opacity=".24"/><stop offset="1" stop-color="#2288ed" stop-opacity=".01"/></linearGradient></defs>
 <path d="M0 16H600M0 70H600M0 125H600" stroke="#dde5ee" stroke-dasharray="4 4"/>
 <polygon points="0,140 ${pts.join(" ")} 600,140" fill="url(#fill)"/><polyline points="${pts.join(" ")}" fill="none" stroke="#1679de" stroke-width="2.2" stroke-linejoin="round"/>
 ${(level ? [10, 19] : [])
   .concat(gain ? [24] : [])
   .map(
     (i) =>
       `<circle cx="${pts[i][0]}" cy="${pts[i][1]}" r="5" fill="${i === 24 ? "#008762" : "#df8428"}" stroke="white" stroke-width="2" onclick="go(3)"/>`,
   )
   .join("")}</svg>
 <div class="axis">${[0, 6, 12, 18, 24].map((i) => "<span>" + stamp(i) + "</span>").join("")}</div><div id="brush"></div><div id="tip"></div>`;
  let start = null,
    index = (e) =>
      Math.max(
        0,
        Math.min(
          24,
          Math.round(
            ((e.clientX - plot.getBoundingClientRect().left) /
              plot.clientWidth) *
              24,
          ),
        ),
      );
  function shade() {
    let b = $("brush");
    b.style.display = selection ? "block" : "none";
    if (selection) {
      b.style.left = selection[0] / 0.24 + "%";
      b.style.width = (selection[1] - selection[0]) / 0.24 + "%";
    }
    rank();
  }
  shade();
  plot.onpointerdown = (e) => {
    if (e.target.tagName === "circle") return;
    start = index(e);
    plot.setPointerCapture(e.pointerId);
  };
  plot.onpointermove = (e) => {
    let i = index(e),
      t = $("tip");
    t.style.display = "block";
    t.style.left = Math.min(62, i / 0.24) + "%";
    t.textContent = stamp(i) + " · " + money(values[i]);
    if (start !== null) {
      selection = i === start ? null : [Math.min(i, start), Math.max(i, start)];
      shade();
    }
  };
  plot.onpointerup = plot.onpointercancel = () => {
    start = null;
  };
  plot.onpointerleave = () => {
    $("tip").style.display = "none";
  };
}
function rows(ids) {
  return (
    ids
      .map(
        (
          i,
        ) => `<button class="row" onclick="inspect(${i})">${icon(i === 4 ? 2 : 1)}<span class="name">${names[i]}${page === 1 ? "<small>" + locations[i] + "</small>" : ""}</span>
 ${sizes[i] === null ? "<small>" + (i === 5 ? "权限不足" : "路径不存在") + "</small>" : `<span class="bar"><i style="width:${sizes[i] * 3}%"></i></span><span class="num">${money(sizes[i])}</span><span class="num ${delta(i) > 0 ? "tone" : "green"}">${done.includes(i) ? "已清理" : signed(delta(i))}</span>`} ›</button>`,
      )
      .join("") || "<p>没有匹配的目录</p>"
  );
}
function inspect(i) {
  go(1);
  focusDir = i;
  render();
}
function explorer() {
  if (focusDir >= 0) {
    let i = focusDir;
    return `<button class="blue" onclick="go(1)">‹ 监控目录</button><div class="box"><h2>${names[i]}</h2><p>${locations[i]}</p>${sizes[i] === null ? (i === 5 ? "权限不足，请检查完全磁盘访问权限。" : "路径不存在，请检查目录配置。") : `<div class="flex"><h1>${money(sizes[i])}</h1><button class="primary push" onclick="review(${i})" ${done.includes(i) ? "disabled" : ""}>查看清理方案</button></div>`}</div>
 ${sizes[i] ? `<h2>子目录占用</h2><p class="sub">按需扫描 · 尚无历史样本</p>${(i === 0 ? ["Diskhound", "Runner", "AirClipboard"] : ["Cache", "Data", "Logs"]).map((x, j) => `<div class="row">${icon(1)}<span class="name">${x}</span><span class="bar"><i style="width:${[55, 30, 15][j]}%"></i></span>${money(sizes[i] * [0.55, 0.3, 0.15][j])}</div>`).join("")}` : ""}`;
  }
  return `<div class="flex"><input type="search" placeholder="搜索名称或路径　⌘F" id="query" oninput="query=this.value;renderDirs()"><div class="push">${tabs(times, range, "setRange")}</div></div>
 <div class="flex tools">${tabs(["全部", "增长", "大于 10 GB", "可清理", "异常"], filter, "setFilter")}<select class="push" onchange="sort=this.selectedIndex;renderDirs()" id="sort"><option>按增长量</option><option>按占用</option><option>按名称</option></select></div><div id="list"></div>`;
}
function setFilter(i) {
  filter = i;
  render();
}
function renderDirs() {
  if (focusDir >= 0) return;
  $("query").value = query;
  $("sort").selectedIndex = sort;
  $("list").innerHTML = rows(
    names
      .map((_, i) => i)
      .filter(
        (i) =>
          (names[i] + locations[i])
            .toLowerCase()
            .includes(query.toLowerCase()) &&
          [true, delta(i) > 0, sizes[i] > 10, sizes[i] > 0, sizes[i] === null][
            filter
          ],
      )
      .sort(
        (a, b) =>
          [
            delta(b) - delta(a),
            sizes[b] - sizes[a],
            names[a].localeCompare(names[b]),
          ][sort],
      ),
  );
}
