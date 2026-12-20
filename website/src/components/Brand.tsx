import { cn } from "@/lib/utils";

interface BrandProps {
  className?: string;
}

export function Brand({ className }: BrandProps) {
  return (
    <a
      href="#"
      className={cn(
        "inline-flex items-center gap-1.5 text-[21px] font-bold tracking-[-0.8px] text-foreground no-underline",
        className,
      )}
    >
      <img
        src="/app-icon.png"
        alt="Diskhound"
        width={36}
        height={36}
        className="size-9 shrink-0 select-none"
      />
      <span>Diskhound</span>
    </a>
  );
}
