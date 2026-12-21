import { ReleaseDownload } from "@/components/ReleaseDownload";
import { useState } from "react";
import { Check, Copy, MousePointerClick, Play } from "lucide-react";
import { DashboardWindow } from "@/components/DashboardWindow";
import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
  DialogTrigger,
} from "@/components/ui/dialog";
import { INSTALL_COMMAND, type Locale, type SiteCopy } from "@/data/content";

interface HeroSectionProps {
  locale: Locale;
  copy: SiteCopy;
}

export function HeroSection({ locale, copy }: HeroSectionProps) {
  const [copied, setCopied] = useState(false);

  const handleCopy = async () => {
    try {
      await navigator.clipboard.writeText(INSTALL_COMMAND);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1800);
    } catch {
      setCopied(false);
    }
  };

  return (
    <section className="hero-grid relative border border-b-0 border-border px-5 text-center sm:px-8">
      <div className="pt-[59px] pb-[38px]">
        <div className="font-mono text-xs tracking-[1.4px] text-muted-foreground">
          {copy.hero.eyebrow}
        </div>

        <h1 className="mx-auto my-[18px] max-w-[780px] text-[38px] leading-[1.18] font-[650] tracking-[-1.6px] text-foreground sm:text-[52px] md:text-[59px] md:tracking-[-2.6px]">
          {copy.hero.title}
        </h1>

        <p className="mx-auto max-w-[600px] text-[16px] text-muted-foreground sm:text-[17px]">
          {copy.hero.subtitle}
        </p>

        <ReleaseDownload locale={locale} />

        <div className="mx-auto mt-7 flex w-fit flex-wrap items-center justify-center gap-3">
          <Dialog>
            <DialogTrigger
              render={
                <Button variant="default">
                  <MousePointerClick className="size-[18px]" strokeWidth={1.7} />
                  {copy.hero.demoButton}
                </Button>
              }
            />
            <DialogContent>
              <DialogHeader>
                <DialogTitle>{copy.dialogs.demoTitle}</DialogTitle>
                <DialogDescription>
                  {copy.dialogs.demoDescription}
                </DialogDescription>
              </DialogHeader>
              <p className="mt-4 text-sm leading-relaxed text-muted-foreground">
                {copy.dialogs.demoBody}
              </p>
              <div className="mt-4 rounded-lg border border-border bg-muted/60 p-3">
                <div className="mb-1.5 text-xs text-muted-foreground">
                  {copy.dialogs.demoCliLabel}
                </div>
                <code className="font-mono text-xs text-foreground">
                  $ {INSTALL_COMMAND}
                </code>
              </div>
            </DialogContent>
          </Dialog>

          <Dialog>
            <DialogTrigger
              render={
                <Button variant="outline">
                  <Play
                    className="size-[16px] fill-current"
                    strokeWidth={1.7}
                  />
                  {copy.hero.videoButton}
                </Button>
              }
            />
            <DialogContent>
              <DialogHeader>
                <DialogTitle>{copy.dialogs.videoTitle}</DialogTitle>
                <DialogDescription>
                  {copy.dialogs.videoDescription}
                </DialogDescription>
              </DialogHeader>
              <div className="mt-4 flex aspect-video flex-col items-center justify-center gap-3 rounded-lg border border-border bg-muted/50 p-6 text-center">
                <div className="flex size-12 items-center justify-center rounded-full border border-border bg-background text-foreground">
                  <Play className="size-5 translate-x-0.5 fill-current" />
                </div>
                <p className="max-w-sm text-xs leading-relaxed text-muted-foreground">
                  {copy.dialogs.videoBody}
                </p>
              </div>
            </DialogContent>
          </Dialog>
        </div>
      </div>

      <DashboardWindow locale={locale} copy={copy.dashboard} />

      <div className="mx-auto mt-8 mb-10 flex w-fit flex-wrap items-center justify-center gap-3 text-[13px] text-muted-foreground">
        <span>{copy.hero.quickInstall}</span>
        <button
          type="button"
          onClick={handleCopy}
          aria-label={copy.hero.copyAria}
          className="group inline-flex h-[46px] cursor-pointer items-center gap-2 rounded-[7px] border border-track bg-background px-[14px] font-mono text-[14px] font-medium text-foreground transition-colors outline-none hover:bg-muted focus-visible:ring-2 focus-visible:ring-ring/40"
        >
          <span className="text-muted-foreground select-none">$</span>
          <span>{INSTALL_COMMAND}</span>
          <span className="ml-4 inline-flex items-center gap-1 text-muted-foreground transition-colors group-hover:text-foreground">
            {copied ? (
              <>
                <Check className="size-4 text-foreground" strokeWidth={2} />
                <span className="font-sans text-xs text-foreground">
                  {copy.hero.copied}
                </span>
              </>
            ) : (
              <Copy className="size-4" strokeWidth={1.7} />
            )}
          </span>
        </button>
      </div>
    </section>
  );
}
