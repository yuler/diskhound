export type Locale = "zh" | "en";
export type TimeRange = "24h" | "7d" | "30d";

export type FeatureIconKey =
  | "space"
  | "graph"
  | "folder"
  | "bell"
  | "clean"
  | "cli";

export interface DashboardSnapshot {
  availableGb: string;
  usedPercent: number;
  linePath: string;
  endPoint: { x: number; y: number };
  timeLabels: [string, string, string, string, string];
  growthLabel: { zh: string; en: string };
  directories: Array<{
    name: string;
    barPercent: number;
    deltaGb: string;
  }>;
}

export const DASHBOARD_DATA: Record<TimeRange, DashboardSnapshot> = {
  "24h": {
    availableGb: "42.6 GB",
    usedPercent: 79,
    linePath:
      "M0 28H30L36 34H60L68 30H82L90 46H109L113 42H134L144 56H163L171 52H182L190 65H216L221 74H243L252 78H266L273 43H292L301 50H316L320 46H332L338 58H356L361 67H373L378 63H392",
    endPoint: { x: 392, y: 63 },
    timeLabels: ["昨天", "06:00", "12:00", "18:00", "现在"],
    growthLabel: { zh: "过去 24 小时", en: "Past 24 hours" },
    directories: [
      { name: "DerivedData", barPercent: 38, deltaGb: "+8.4 GB" },
      { name: "Homebrew", barPercent: 21, deltaGb: "+4.6 GB" },
      { name: "Actions Runner", barPercent: 9, deltaGb: "+2.1 GB" },
    ],
  },
  "7d": {
    availableGb: "42.6 GB",
    usedPercent: 79,
    linePath:
      "M0 22H42L56 32H88L102 44H138L152 38H186L204 58H236L248 76H272L284 40H318L334 54H364L378 63H392",
    endPoint: { x: 392, y: 63 },
    timeLabels: ["7 天前", "5 天前", "3 天前", "昨天", "现在"],
    growthLabel: { zh: "过去 7 天", en: "Past 7 days" },
    directories: [
      { name: "DerivedData", barPercent: 52, deltaGb: "+24.2 GB" },
      { name: "Actions Runner", barPercent: 31, deltaGb: "+14.5 GB" },
      { name: "Homebrew", barPercent: 16, deltaGb: "+7.8 GB" },
    ],
  },
  "30d": {
    availableGb: "42.6 GB",
    usedPercent: 79,
    linePath:
      "M0 18H36L54 26H96L116 40H150L168 62H206L222 34H260L280 56H312L332 72H358L372 58H392",
    endPoint: { x: 392, y: 58 },
    timeLabels: ["30 天前", "21 天前", "14 天前", "7 天前", "现在"],
    growthLabel: { zh: "过去 30 天", en: "Past 30 days" },
    directories: [
      { name: "DerivedData", barPercent: 64, deltaGb: "+58.6 GB" },
      { name: "Actions Runner", barPercent: 41, deltaGb: "+37.4 GB" },
      { name: "Homebrew", barPercent: 18, deltaGb: "+16.2 GB" },
    ],
  },
};

export const TIME_LABELS_EN: Record<
  TimeRange,
  [string, string, string, string, string]
> = {
  "24h": ["Yesterday", "06:00", "12:00", "18:00", "Now"],
  "7d": ["7d ago", "5d ago", "3d ago", "Yesterday", "Now"],
  "30d": ["30d ago", "21d ago", "14d ago", "7d ago", "Now"],
};

export const INSTALL_COMMAND = "./scripts/macos-install.sh";

export interface SiteCopy {
  langLabel: string;
  nav: {
    features: string;
    faq: string;
    testimonials: string;
  };
  theme: {
    toDark: string;
    toLight: string;
  };
  hero: {
    eyebrow: string;
    title: string;
    subtitle: string;
    demoButton: string;
    videoButton: string;
    quickInstall: string;
    copied: string;
    copyAria: string;
  };
  dashboard: {
    diskSpace: string;
    realAvailable: string;
    trendTitle: string;
    dirGrowth: string;
  };
  dialogs: {
    demoTitle: string;
    demoDescription: string;
    demoBody: string;
    demoCliLabel: string;
    videoTitle: string;
    videoDescription: string;
    videoBody: string;
    privacyTitle: string;
    privacyDescription: string;
    privacyPoints: string[];
  };
  features: {
    title: string;
    items: Array<{
      icon: FeatureIconKey;
      title: string;
      description: string;
    }>;
  };
  faq: {
    title: string;
    items: Array<{
      id: string;
      question: string;
      answer: string;
    }>;
  };
  testimonials: {
    title: string;
    placeholderLabel: (index: string) => string;
  };
  footer: {
    privacy: string;
    github: string;
    contact: string;
  };
}

export const COPY: Record<Locale, SiteCopy> = {
  zh: {
    langLabel: "简体中文",
    nav: {
      features: "核心功能",
      faq: "常见问题",
      testimonials: "用户评价",
    },
    theme: {
      toDark: "切换到深色模式",
      toLight: "切换到浅色模式",
    },
    hero: {
      eyebrow: "MACOS 14+  /  APP + CLI",
      title: "随时掌握 Mac 磁盘余量",
      subtitle:
        "跟踪真实可用空间，找出增长最快的目录，在构建中断前收到提醒。",
      demoButton: "体验 macOS 演示",
      videoButton: "观看视频",
      quickInstall: "快速安装",
      copied: "已复制",
      copyAria: "复制安装命令",
    },
    dashboard: {
      diskSpace: "磁盘空间",
      realAvailable: "实际可用",
      trendTitle: "可用空间趋势",
      dirGrowth: "目录增长",
    },
    dialogs: {
      demoTitle: "macOS 交互演示",
      demoDescription: "原生 macOS 界面定稿后将开放完整交互演示。",
      demoBody:
        "你可以先直接在首页上方的 Diskhound 窗口中切换 24h / 7d / 30d 趋势视图，或在本地 Mac 仓库根目录执行安装脚本体验完整菜单栏应用与 CLI。",
      demoCliLabel: "本地体验命令",
      videoTitle: "产品演示视频",
      videoDescription: "演示视频将在 macOS 界面定稿后录制上线。",
      videoBody:
        "视频将完整展示菜单栏实时余量监控、APFS 真实可用空间红线告警、目录增长排行以及一键执行清理方案的工作流。",
      privacyTitle: "隐私政策",
      privacyDescription: "Diskhound 默认完全在本地运行，不收集任何遥测数据。",
      privacyPoints: [
        "磁盘余量与目录历史仅保存在本地 SQLite 数据库（~/Library/Application Support/diskhound/history.db），默认 90 天自动清理。",
        "配置文件与清理方案以纯文本 TOML 存放在 ~/.config/diskhound/，完全归你掌控。",
        "仅在你主动配置 Webhook URL 或自定义 Command Hook 时，才会在触发告警时向外发送通知。",
      ],
    },
    features: {
      title: "核心功能",
      items: [
        {
          icon: "space",
          title: "真实可用空间",
          description: "区分 APFS 可用空间和可清除空间。",
        },
        {
          icon: "graph",
          title: "容量趋势",
          description: "回看 24 小时、7 天或 30 天的变化。",
        },
        {
          icon: "folder",
          title: "目录增长排行",
          description: "找出过去一天增长最快的目录。",
        },
        {
          icon: "bell",
          title: "空间告警",
          description: "用本地通知、命令或 Webhook 接收提醒。",
        },
        {
          icon: "clean",
          title: "清理方案",
          description: "先看预计可释放的空间，再选择执行。",
        },
        {
          icon: "cli",
          title: "命令行工具",
          description: "通过 SSH 查看状态、扫描目录和运行清理。",
        },
      ],
    },
    faq: {
      title: "常见问题",
      items: [
        {
          id: "finder-diff",
          question: "为什么可用空间和 Finder 显示的不同？",
          answer:
            "Finder 默认会把 APFS 的「可清除空间（Purgeable）」算作可用空间，但 Xcode 构建、Homebrew 或 GitHub Runner 在写入时并不会触发系统即时回收，仍可能直接报 ENOSPC。Diskhound 将真实的非可清除空间作为红线，并单独展示可清除空间。",
        },
        {
          id: "github-runner",
          question: "能监控自托管的 GitHub Runner 吗？",
          answer:
            "可以。Diskhound 专为 Mac mini 半服务器和自托管 GitHub Actions Runner 设计，支持通过 CLI（diskhound status / scan / history）在 SSH 中排查，也支持通过 Command Hook 或 Webhook 把告警接入你的通知渠道。",
        },
        {
          id: "auto-delete",
          question: "Diskhound 会自动删除文件吗？",
          answer:
            "不会。Diskhound 永远不会在后台静默删除你的文件。所有清理方案都会先展示预计可释放的空间和将执行的命令，由你确认后手动或显式通过 CLI（diskhound clean --run）执行。",
        },
        {
          id: "history-storage",
          question: "历史数据保存在哪里？",
          answer:
            "所有采样记录都保存在本地 SQLite 数据库 ~/Library/Application Support/diskhound/history.db 中（自动保留 90 天）；配置和清理规则位于 ~/.config/diskhound/config.toml 与 recipes.toml。",
        },
      ],
    },
    testimonials: {
      title: "用户评价",
      placeholderLabel: (index) => `头像与署名 · 待补充 ${index}`,
    },
    footer: {
      privacy: "隐私政策",
      github: "GitHub ↗",
      contact: "联系我们 ↗",
    },
  },
  en: {
    langLabel: "English",
    nav: {
      features: "Features",
      faq: "FAQ",
      testimonials: "Testimonials",
    },
    theme: {
      toDark: "Switch to dark mode",
      toLight: "Switch to light mode",
    },
    hero: {
      eyebrow: "MACOS 14+  /  APP + CLI",
      title: "Always know your Mac disk headroom",
      subtitle:
        "Track true APFS available space, spot the fastest-growing directories, and get alerted before builds fail.",
      demoButton: "Try macOS Demo",
      videoButton: "Watch Video",
      quickInstall: "Quick install",
      copied: "Copied",
      copyAria: "Copy install command",
    },
    dashboard: {
      diskSpace: "Disk Space",
      realAvailable: "Hard Available",
      trendTitle: "Available Space Trend",
      dirGrowth: "Directory Growth",
    },
    dialogs: {
      demoTitle: "macOS Interactive Demo",
      demoDescription:
        "The full interactive macOS showcase will launch once the native UI is finalized.",
      demoBody:
        "You can switch between 24h / 7d / 30d right inside the Diskhound window above, or run the install script from the repository root on macOS to try the menu bar app and CLI.",
      demoCliLabel: "Install locally",
      videoTitle: "Product Walkthrough Video",
      videoDescription:
        "A walkthrough video will be recorded once the macOS interface is finalized.",
      videoBody:
        "It will cover live menu bar headroom monitoring, APFS hard-available redline alerts, 24h directory growth rankings, and explicit cleanup playbooks.",
      privacyTitle: "Privacy Policy",
      privacyDescription:
        "Diskhound runs entirely locally with zero telemetry or cloud accounts.",
      privacyPoints: [
        "Disk headroom and directory history stay in a local SQLite database (~/Library/Application Support/diskhound/history.db), automatically pruned at 90 days.",
        "Configuration and cleanup playbooks live as plain-text TOML files in ~/.config/diskhound/.",
        "Outbound network requests only happen if you explicitly configure a Webhook URL or custom Command Hook.",
      ],
    },
    features: {
      title: "Core Features",
      items: [
        {
          icon: "space",
          title: "True Available Space",
          description:
            "Separates APFS hard-available headroom from purgeable space.",
        },
        {
          icon: "graph",
          title: "Capacity Trends",
          description:
            "Review 24-hour, 7-day, or 30-day headroom trajectories.",
        },
        {
          icon: "folder",
          title: "Directory Growth",
          description:
            "Pinpoint which directories grew fastest over the past day.",
        },
        {
          icon: "bell",
          title: "Headroom Alerts",
          description:
            "Receive alerts via local notifications, shell commands, or Webhooks.",
        },
        {
          icon: "clean",
          title: "Cleanup Playbooks",
          description:
            "Preview estimated reclaimable space before running any cleanup.",
        },
        {
          icon: "cli",
          title: "Companion CLI",
          description:
            "Check status, scan directories, and run cleanups over SSH.",
        },
      ],
    },
    faq: {
      title: "FAQ",
      items: [
        {
          id: "finder-diff",
          question: "Why does available space differ from Finder?",
          answer:
            "Finder includes APFS purgeable space in its free-space figure, but Xcode builds, Homebrew, and GitHub Runners can still hit ENOSPC before macOS reclaims it. Diskhound tracks strict non-purgeable space as your redline while displaying purgeable space separately.",
        },
        {
          id: "github-runner",
          question: "Can it monitor self-hosted GitHub Runners?",
          answer:
            "Yes. Diskhound is built for Mac mini half-servers and self-hosted GitHub Actions Runners. You can inspect status over SSH with the diskhound CLI and wire alerts into your own notification tooling via Command Hooks or Webhooks.",
        },
        {
          id: "auto-delete",
          question: "Does Diskhound delete files automatically?",
          answer:
            "Never. Diskhound never silently removes files in the background. Cleanup recipes always show estimated reclaimable space first and only run when you explicitly trigger them in the app or via diskhound clean --run.",
        },
        {
          id: "history-storage",
          question: "Where is historical data stored?",
          answer:
            "All history is stored locally in ~/Library/Application Support/diskhound/history.db (auto-pruned at 90 days). Your config and cleanup recipes are plain-text TOML files in ~/.config/diskhound/.",
        },
      ],
    },
    testimonials: {
      title: "Testimonials",
      placeholderLabel: (index) => `Avatar & attribution · Coming soon ${index}`,
    },
    footer: {
      privacy: "Privacy",
      github: "GitHub ↗",
      contact: "Contact ↗",
    },
  },
};
