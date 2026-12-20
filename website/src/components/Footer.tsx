import { Brand } from "@/components/Brand";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
  DialogTrigger,
} from "@/components/ui/dialog";
import type { SiteCopy } from "@/data/content";

interface FooterProps {
  copy: SiteCopy;
}

export function Footer({ copy }: FooterProps) {
  return (
    <footer className="flex min-h-[94px] flex-wrap items-center justify-between gap-4 border-t border-border py-6 text-sm">
      <Brand />

      <div className="flex items-center gap-7 text-muted-foreground">
        <Dialog>
          <DialogTrigger className="cursor-pointer transition-colors outline-none hover:text-foreground focus-visible:ring-2 focus-visible:ring-ring/40">
            {copy.footer.privacy}
          </DialogTrigger>
          <DialogContent>
            <DialogHeader>
              <DialogTitle>{copy.dialogs.privacyTitle}</DialogTitle>
              <DialogDescription>
                {copy.dialogs.privacyDescription}
              </DialogDescription>
            </DialogHeader>
            <ul className="mt-4 list-disc space-y-2.5 pl-5 text-sm leading-relaxed text-muted-foreground">
              {copy.dialogs.privacyPoints.map((point) => (
                <li key={point}>{point}</li>
              ))}
            </ul>
          </DialogContent>
        </Dialog>

        <a
          href="https://github.com/yuler/diskhound"
          target="_blank"
          rel="noreferrer"
          className="transition-colors hover:text-foreground"
        >
          {copy.footer.github}
        </a>

        <a
          href="https://github.com/yuler/diskhound/issues"
          target="_blank"
          rel="noreferrer"
          className="transition-colors hover:text-foreground"
        >
          {copy.footer.contact}
        </a>
      </div>
    </footer>
  );
}
