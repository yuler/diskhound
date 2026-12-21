import { useEffect, useState } from "react";
import { Download } from "lucide-react";
import type { Locale } from "@/data/content";

interface Release {
  version: string;
  date: string;
  url: string;
  notes: string;
  sha256: string;
}

export function ReleaseDownload({ locale }: { locale: Locale }) {
  const [versions, setVersions] = useState<Release[]>([]);
  useEffect(() => {
    const controller = new AbortController();
    fetch("/releases.json", { signal: controller.signal, cache: "no-cache" })
      .then((response) => (response.ok ? response.json() : []))
      .then((data) => {
        if (Array.isArray(data)) setVersions(data);
      })
      .catch(() => {});
    return () => controller.abort();
  }, []);
  const latest = versions[0];
  if (!latest) return null;
  const zh = locale === "zh";
  return (
    <div className="mt-6 flex flex-col items-center gap-2">
      <a
        href={latest.url}
        className="inline-flex items-center gap-2 rounded-lg bg-foreground px-5 py-3 font-medium text-background"
      >
        <Download size={16} />
        {zh ? "下载" : "Download"} Diskhound {latest.version}
      </a>
      <p className="text-xs text-muted-foreground">
        macOS 14+ · Universal · {latest.date}
      </p>
      <details className="max-w-full text-xs">
        <summary className="cursor-pointer">
          {zh ? "更新日志、历史版本与校验值" : "Release notes, previous versions and checksum"}
        </summary>
        <code className="my-2 block break-all">SHA-256 {latest.sha256}</code>
        {versions.map((release) => (
          <p key={release.version}>
            <a className="underline" href={release.notes}>
              v{release.version} · {release.date}
            </a>{" "}
            <a href={release.url}>DMG ↓</a>
          </p>
        ))}
      </details>
    </div>
  );
}
