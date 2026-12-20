import {
  Bell,
  Folder,
  PieChart,
  SlidersVertical,
  Terminal,
  TrendingUp,
} from "lucide-react";
import type { FeatureIconKey, SiteCopy } from "@/data/content";
import { cn } from "@/lib/utils";

interface FeaturesSectionProps {
  copy: SiteCopy["features"];
}

function FeatureIcon({ type }: { type: FeatureIconKey }) {
  const props = {
    className: "mb-[18px] block size-6 text-foreground",
    strokeWidth: 1.7,
    "aria-hidden": true as const,
  };

  switch (type) {
    case "space":
      return <PieChart {...props} />;
    case "graph":
      return <TrendingUp {...props} />;
    case "folder":
      return <Folder {...props} />;
    case "bell":
      return <Bell {...props} />;
    case "clean":
      return <SlidersVertical {...props} />;
    case "cli":
      return <Terminal {...props} />;
  }
}

export function FeaturesSection({ copy }: FeaturesSectionProps) {
  return (
    <section id="features" className="relative border border-b-0 border-border">
      <h2 className="px-6 py-8 text-center text-[29px] font-semibold tracking-[-1px] text-foreground sm:px-9">
        {copy.title}
      </h2>

      <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3">
        {copy.items.map((item, idx) => (
          <article
            key={item.title}
            className={cn(
              "border-t border-border px-7 py-7 sm:px-[34px]",
              idx % 2 !== 0 && "sm:border-l lg:border-l-0",
              idx % 3 !== 0 && "lg:border-l",
            )}
          >
            <FeatureIcon type={item.icon} />
            <h3 className="text-[18px] font-semibold text-foreground">
              {item.title}
            </h3>
            <p className="mt-[7px] text-[14px] text-muted-foreground">
              {item.description}
            </p>
          </article>
        ))}
      </div>
    </section>
  );
}
