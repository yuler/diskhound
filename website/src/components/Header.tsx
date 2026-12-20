import { Check, ChevronDown, Globe, Moon, Sun } from "lucide-react";
import { Brand } from "@/components/Brand";
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuTrigger,
} from "@/components/ui/dropdown-menu";
import type { Locale, SiteCopy } from "@/data/content";

interface HeaderProps {
  locale: Locale;
  onLocaleChange: (locale: Locale) => void;
  theme: "light" | "dark";
  onToggleTheme: () => void;
  copy: SiteCopy;
}

export function Header({
  locale,
  onLocaleChange,
  theme,
  onToggleTheme,
  copy,
}: HeaderProps) {
  return (
    <header className="flex h-[76px] items-center justify-between gap-4 text-sm">
      <Brand />

      <nav
        aria-label="Primary"
        className="hidden items-center gap-7 text-muted-foreground md:flex"
      >
        <a
          href="#features"
          className="transition-colors hover:text-foreground"
        >
          {copy.nav.features}
        </a>
        <a href="#faq" className="transition-colors hover:text-foreground">
          {copy.nav.faq}
        </a>
        <a
          href="#testimonials"
          className="transition-colors hover:text-foreground"
        >
          {copy.nav.testimonials}
        </a>
      </nav>

      <div className="flex items-center gap-1.5">
        <DropdownMenu>
          <DropdownMenuTrigger aria-label="Language">
            <Globe className="size-[18px]" strokeWidth={1.7} />
            <span>{copy.langLabel}</span>
            <ChevronDown className="size-4 text-muted-foreground" strokeWidth={1.7} />
          </DropdownMenuTrigger>
          <DropdownMenuContent align="end">
            <DropdownMenuItem onClick={() => onLocaleChange("zh")}>
              <span>简体中文</span>
              {locale === "zh" && <Check className="size-3.5" strokeWidth={2} />}
            </DropdownMenuItem>
            <DropdownMenuItem onClick={() => onLocaleChange("en")}>
              <span>English</span>
              {locale === "en" && <Check className="size-3.5" strokeWidth={2} />}
            </DropdownMenuItem>
          </DropdownMenuContent>
        </DropdownMenu>

        <div className="ml-2 border-l border-border pl-3">
          <button
            type="button"
            onClick={onToggleTheme}
            aria-label={theme === "dark" ? copy.theme.toLight : copy.theme.toDark}
            title={theme === "dark" ? copy.theme.toLight : copy.theme.toDark}
            className="inline-flex size-8 cursor-pointer items-center justify-center rounded-md text-foreground transition-colors outline-none hover:bg-muted focus-visible:ring-2 focus-visible:ring-ring/40"
          >
            {theme === "dark" ? (
              <Sun className="size-[18px]" strokeWidth={1.7} />
            ) : (
              <Moon className="size-[18px]" strokeWidth={1.7} />
            )}
          </button>
        </div>
      </div>
    </header>
  );
}
