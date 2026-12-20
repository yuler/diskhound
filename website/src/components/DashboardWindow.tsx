import { useId, useState } from "react";
import { Folder } from "lucide-react";
import {
  DASHBOARD_DATA,
  TIME_LABELS_EN,
  type Locale,
  type SiteCopy,
  type TimeRange,
} from "@/data/content";
import { Tabs, TabsList, TabsTrigger } from "@/components/ui/tabs";

interface DashboardWindowProps {
  locale: Locale;
  copy: SiteCopy["dashboard"];
}

export function DashboardWindow({ locale, copy }: DashboardWindowProps) {
  const [range, setRange] = useState<TimeRange>("24h");
  const gradientId = useId();
  const snapshot = DASHBOARD_DATA[range];
  const timeLabels =
    locale === "zh" ? snapshot.timeLabels : TIME_LABELS_EN[range];

  return (
    <div className="window-elevation mx-auto w-full max-w-[762px] rounded-[12px] border border-track bg-background text-left text-[14px]">
      {/* macOS Titlebar */}
      <div className="relative flex h-[42px] items-center justify-center border-b border-border font-semibold">
        <span
          aria-hidden="true"
          className="absolute left-[15px] text-[13px] tracking-[2px] text-muted-foreground select-none"
        >
          ● ● ●
        </span>
        <span>Diskhound</span>
      </div>

      {/* Dashboard Grid */}
      <div className="grid grid-cols-1 gap-3 p-4 md:grid-cols-[36%_1fr]">
        {/* Left: Disk Space Summary */}
        <div className="flex flex-col rounded-[8px] border border-border px-[18px] py-[15px] md:row-span-2">
          <div className="font-semibold text-foreground">{copy.diskSpace}</div>
          <div
            className="mx-auto my-5 flex size-[178px] flex-col items-center justify-center rounded-full text-[13px] text-muted-foreground md:my-auto"
            style={{
              background: `radial-gradient(closest-side, var(--background) 87%, transparent 88%), conic-gradient(var(--foreground) 0 ${snapshot.usedPercent}%, var(--track) ${snapshot.usedPercent}%)`,
            }}
          >
            <strong className="text-[29px] leading-tight font-bold tracking-[-1px] text-foreground">
              {snapshot.availableGb}
            </strong>
            <span>{copy.realAvailable}</span>
          </div>
          <small className="text-center text-xs text-muted-foreground">
            Macintosh HD
          </small>
        </div>

        {/* Top Right: Available Space Trend */}
        <div className="rounded-[8px] border border-border px-[18px] py-[15px]">
          <Tabs
            value={range}
            onValueChange={(value) => setRange(value as TimeRange)}
          >
            <div className="flex items-center justify-between gap-2">
              <span className="font-semibold text-foreground">
                {copy.trendTitle}
              </span>
              <TabsList aria-label={copy.trendTitle}>
                <TabsTrigger value="24h">24h</TabsTrigger>
                <TabsTrigger value="7d">7d</TabsTrigger>
                <TabsTrigger value="30d">30d</TabsTrigger>
              </TabsList>
            </div>

            <svg
              viewBox="0 0 400 116"
              className="my-2 block w-full text-foreground"
              role="img"
              aria-label={`${copy.trendTitle} (${range})`}
            >
              <defs>
                <linearGradient id={gradientId} x2="0" y2="1">
                  <stop stopColor="currentColor" stopOpacity="0.19" />
                  <stop offset="1" stopColor="currentColor" stopOpacity="0" />
                </linearGradient>
              </defs>
              <path
                d="M0 20H400M0 47H400M0 74H400M0 101H400"
                stroke="currentColor"
                opacity="0.15"
                strokeDasharray="3 4"
              />
              <path
                d={`${snapshot.linePath}V110H0Z`}
                fill={`url(#${gradientId})`}
              />
              <path
                d={snapshot.linePath}
                stroke="currentColor"
                strokeWidth="2.3"
                fill="none"
              />
              <circle
                cx={snapshot.endPoint.x}
                cy={snapshot.endPoint.y}
                r="4"
                fill="currentColor"
              />
            </svg>

            <div className="flex items-center justify-between font-mono text-[11px] text-muted-foreground">
              {timeLabels.map((label) => (
                <span key={label}>{label}</span>
              ))}
            </div>
          </Tabs>
        </div>

        {/* Bottom Right: Directory Growth */}
        <div className="rounded-[8px] border border-border px-[18px] py-[15px]">
          <div className="flex items-center justify-between gap-2">
            <span className="font-semibold text-foreground">
              {copy.dirGrowth}
            </span>
            <small className="font-mono text-xs text-muted-foreground">
              {snapshot.growthLabel[locale]}
            </small>
          </div>

          <div className="mt-2.5 flex flex-col gap-[9px]">
            {snapshot.directories.map((dir) => (
              <div
                key={dir.name}
                className="flex items-center gap-[7px] text-xs text-foreground"
              >
                <Folder
                  className="size-[14px] shrink-0 text-foreground"
                  strokeWidth={1.7}
                  aria-hidden="true"
                />
                <span className="truncate">{dir.name}</span>
                <span
                  aria-hidden="true"
                  className="ml-auto h-[5px] rounded-[4px] bg-foreground transition-[width] duration-300"
                  style={{ width: `${dir.barPercent}%` }}
                />
                <span className="w-[56px] shrink-0 text-right font-mono tabular-nums text-foreground">
                  {dir.deltaGb}
                </span>
              </div>
            ))}
          </div>
        </div>
      </div>
    </div>
  );
}
