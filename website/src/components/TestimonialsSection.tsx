import type { SiteCopy } from "@/data/content";
import { cn } from "@/lib/utils";

interface TestimonialsSectionProps {
  copy: SiteCopy["testimonials"];
}

const SLOTS = ["01", "02", "03"] as const;

export function TestimonialsSection({ copy }: TestimonialsSectionProps) {
  return (
    <section
      id="testimonials"
      className="relative border border-b-0 border-border"
    >
      <h2 className="px-6 py-8 text-center text-[29px] font-semibold tracking-[-1px] text-foreground sm:px-9">
        {copy.title}
      </h2>

      <div className="grid grid-cols-1 md:grid-cols-3">
        {SLOTS.map((slot, idx) => (
          <article
            key={slot}
            className={cn(
              "border-t border-border px-7 py-7 sm:px-[34px]",
              idx > 0 && "md:border-l",
            )}
          >
            <em className="block font-serif text-[40px] leading-none text-foreground not-italic">
              “
            </em>
            <div
              aria-hidden="true"
              className="mb-10 h-2 w-[96%] bg-track shadow-[0_16px_0_var(--track)]"
            />
            <small className="text-xs text-muted-foreground">
              {copy.placeholderLabel(slot)}
            </small>
          </article>
        ))}
      </div>
    </section>
  );
}
