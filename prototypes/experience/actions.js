function openTray() {
  if (pop.innerHTML) {
    pop.innerHTML = "";
    return;
  }
  pop.innerHTML = `<div class="flex"><img src="../../design/app-icon.png" alt=""><b>Diskhound</b><button class="push" onclick="settings()">设置 ⌘,</button></div>${metric(true)}
 <div class="box"><b class="tone">${summary()}</b><p>${level && !done.length ? "过去 24 小时可用空间减少 18.2 GB，Xcode 增长了 12.4 GB。" : done.length ? "清理已完成，详情见活动。" : "过去 24 小时未发现异常增长。"}</p><button class="outline" onclick="inspect(0)">检查 Xcode</button> <button class="primary" onclick="go(2)">查看清理方案</button></div>
 <div class="flex"><button onclick="go(0)">打开主窗口</button><button class="push" onclick="pop.innerHTML='';scan()">↻ 扫描</button></div>`;
}
function scan() {
  if (scanner) return;
  win.classList.add("scan");
  scanner = setTimeout(() => {
    scanner = null;
    win.classList.remove("scan");
    render();
  }, 1200);
  render();
}
const risk = (i) => [1, 3, 4].includes(i);
const commands = [
  "移除构建缓存，下次编译会重新生成。",
  "移除未使用的 Docker 数据，可能需要重新拉取镜像。",
  "移除已下载的软件包缓存。",
  "移除构建工作目录，请先确认没有运行中的任务。",
  "永久移除废纸篓中的文件，无法撤销。",
];
const estimates = [12.4, null, 3.2, 6.8, 1.2];
function review(i) {
  if (!running) picked = new Set([i]);
  go(2);
}
function changeKind(i) {
  kind = i;
  render();
}
let result = "",
  queue = [];
const total = () =>
  money([...picked].reduce((a, i) => a + (estimates[i] || 0), 0)) +
  (picked.has(1) ? " + 未知" : "");
function cleanups() {
  const ids = [0, 1, 2, 3, 4].filter(
    (i) =>
      [true, !risk(i) && !done.includes(i), risk(i), done.includes(i)][kind],
  );
  return `<div class="flex"><h2>清理方案</h2><div class="push">${tabs(["全部", "推荐", "谨慎", "最近执行"], kind, "changeKind")}</div></div>
 ${result}${ids.map((i) => `<label class="row"><input type="checkbox" ${picked.has(i) ? "checked" : ""} ${done.includes(i) || running ? "disabled" : ""} onchange="this.checked?picked.add(${i}):picked.delete(${i});render()"><span class="name">${names[i]}<small>${commands[i]}</small></span><span class="${risk(i) ? "tone" : "green"}">${risk(i) ? "谨慎" : "低风险"}</span><b class="num">${done.includes(i) ? "已完成" : estimates[i] ? money(estimates[i]) : "未知"}</b></label>`).join("") || "<p>暂无记录</p>"}
 <div class="flex box">${running ? "正在模拟清理 " + names[queue[0]] + '…<button class="push outline" onclick="stop()">停止</button>' : `已选 ${picked.size} 项　预计释放 ${total()}<button class="primary push" onclick="confirmRun()" ${!picked.size ? "disabled" : ""}>检查并运行…</button>`}</div><small>模拟演示 · 不执行命令，不删除文件。</small>`;
}
function show(html) {
  pop.innerHTML = "";
  modal.innerHTML = html;
  if (!modal.open) modal.showModal();
}
function confirmRun(rest = null) {
  if (rest === null) rest = [...picked].filter(risk);
  else if (!rest.length) {
    start();
    return;
  }
  const item = rest.shift(),
    next = JSON.stringify(rest);
  show(
    `<h2>${item === undefined ? "确认模拟清理" : "单独确认 · " + names[item]}</h2><p>${item === undefined ? [...picked].map((i) => names[i]).join("、") : commands[item]}</p><p>共 ${picked.size} 项，预计释放 ${total()}。仅模拟。</p><div class="flex"><button class="push" onclick="modal.close()">取消</button><button class="primary" onclick='confirmRun(${next})'>${rest.length ? "确认并继续" : "开始模拟"}</button></div>`,
  );
}
function start() {
  modal.close();
  queue = [...picked];
  const before = free;
  result = "";
  running = setInterval(() => {
    let i = queue.shift(),
      gain = estimates[i] || 4.1;
    free += gain;
    sizes[i] -= gain;
    done.push(i);
    picked.delete(i);
    events.unshift([3, "现在", names[i] + " 清理完成", "+" + money(gain)]);
    if (!queue.length) {
      clearInterval(running);
      running = null;
      result = `<div class="box success"><b class="green">✓　+${money(free - before)}</b><p>卷可用空间变化　${money(before)} → ${money(free)}</p><button class="blue" onclick="go(3)">查看活动 ›</button></div>`;
    }
    render();
  }, 1200);
  render();
}
function stop() {
  clearInterval(running);
  running = null;
  events.unshift([3, "现在", "清理已停止", "未执行 " + queue.length + " 项"]);
  result = "<p>已停止，保留已完成的结果。</p>";
  render();
}
function activity() {
  return `<div class="flex"><h2>今天</h2><div class="push">${tabs(["全部", "增长", "告警", "清理"], kind, "changeKind")}</div></div>${
    events
      .filter((e) => !kind || e[0] === kind)
      .map(
        ([type, t, label, v]) =>
          `<button class="row" onclick="${type === 1 ? "inspect(0)" : type === 2 ? "go(0)" : "go(2)"}"><small>${t}</small>${icon(type === 1 ? 1 : type === 2 ? 3 : 2)}<span class="name">${label}</span><b>${v}</b> ›</button>`,
      )
      .join("") || "<p>暂无记录</p>"
  }`;
}
const prefs = [
    "登录时启动",
    "在 Dock 显示",
    "低电量时减少扫描",
    "本机通知",
    "自动检查更新",
    "自动下载更新",
  ],
  checks = [true, true, true, true, true, false];
function settings(i = 0) {
  let options = ["通用", "监控", "目录", "通知", "更新", "高级", "关于"];
  const toggle = (j) =>
    `<label class="row"><input type="checkbox" ${checks[j] ? "checked" : ""} onchange="checks[${j}]=this.checked">${prefs[j]}</label>`;
  show(`<div class="flex"><h2>设置</h2><button class="push" onclick="modal.close()">完成</button></div><div class="tools flex">${tabs(options, i, "settings")}</div>
 ${[toggle(0) + toggle(1), toggle(2) + "<p>容量采样每 60 秒 · 目录每 10 分钟</p>", names.slice(0, 4).join(" · "), toggle(3), toggle(4) + toggle(5) + '<p>Diskhound 0.1.0 · 稳定版</p><button class="outline" onclick="this.textContent=\'已是最新版本（模拟）\'">检查更新</button>', "历史保留 90 天 · CLI 跟随应用升级", "Diskhound · macOS 14+ · Universal"][i]}<p class="sub">预览设置仅在本次页面内生效。</p>`);
}
document.addEventListener("pointerdown", (e) => {
  if (!pop.contains(e.target) && e.target !== $("tray")) pop.innerHTML = "";
});
document.addEventListener("keydown", (e) => {
  if (e.key === "Escape") pop.innerHTML = "";
  if (modal.open || e.target.matches("input,select,textarea,[contenteditable]"))
    return;
  if (e.metaKey || e.ctrlKey) {
    if (!["1", "2", "3", "4", ",", "r", "f"].includes(e.key)) return;
    e.preventDefault();
    if (e.key === ",") settings();
    else if (e.key === "r") scan();
    else if (e.key === "f") {
      go(1);
      $("query").focus();
    } else go(+e.key - 1);
  } else if (["ArrowLeft", "ArrowRight"].includes(e.key))
    cycle(e.key === "ArrowLeft" ? -1 : 1);
});
reset(new URLSearchParams(location.search).get("level") || 1);
