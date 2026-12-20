import {
  Accordion,
  AccordionContent,
  AccordionItem,
  AccordionTrigger,
} from "@/components/ui/accordion";
import type { SiteCopy } from "@/data/content";

interface FaqSectionProps {
  copy: SiteCopy["faq"];
}

export function FaqSection({ copy }: FaqSectionProps) {
  return (
    <section
      id="faq"
      className="relative grid grid-cols-1 border border-b-0 border-border md:grid-cols-[1fr_2fr]"
    >
      <h2 className="px-6 pt-8 pb-2 text-left text-[29px] font-semibold tracking-[-1px] text-foreground md:px-9 md:py-8">
        {copy.title}
      </h2>

      <div className="px-6 py-4 md:py-4 md:pr-9 md:pl-0">
        <Accordion>
          {copy.items.map((item) => (
            <AccordionItem key={item.id} value={item.id}>
              <AccordionTrigger>{item.question}</AccordionTrigger>
              <AccordionContent>{item.answer}</AccordionContent>
            </AccordionItem>
          ))}
        </Accordion>
      </div>
    </section>
  );
}
