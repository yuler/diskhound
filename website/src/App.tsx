import { useEffect, useState } from "react";
import { FaqSection } from "@/components/FaqSection";
import { FeaturesSection } from "@/components/FeaturesSection";
import { Footer } from "@/components/Footer";
import { Header } from "@/components/Header";
import { HeroSection } from "@/components/HeroSection";
import { TestimonialsSection } from "@/components/TestimonialsSection";
import { COPY, type Locale } from "@/data/content";

type Theme = "light" | "dark";

function getInitialTheme(): Theme {
  if (typeof window === "undefined") return "light";
  try {
    return localStorage.getItem("diskhound-theme") === "dark" ? "dark" : "light";
  } catch {
    return "light";
  }
}

function getInitialLocale(): Locale {
  if (typeof window === "undefined") return "zh";
  try {
    return localStorage.getItem("diskhound-locale") === "en" ? "en" : "zh";
  } catch {
    return "zh";
  }
}

export function App() {
  const [theme, setTheme] = useState<Theme>(getInitialTheme);
  const [locale, setLocale] = useState<Locale>(getInitialLocale);

  useEffect(() => {
    const root = document.documentElement;
    root.classList.toggle("dark", theme === "dark");
    try {
      localStorage.setItem("diskhound-theme", theme);
    } catch {
      // ignore storage errors
    }
  }, [theme]);

  useEffect(() => {
    document.documentElement.lang = locale === "zh" ? "zh-CN" : "en";
    document.title =
      locale === "zh"
        ? "Diskhound — 随时掌握 Mac 磁盘余量"
        : "Diskhound — Always know your Mac disk headroom";
    try {
      localStorage.setItem("diskhound-locale", locale);
    } catch {
      // ignore storage errors
    }
  }, [locale]);

  const copy = COPY[locale];

  return (
    <div className="min-h-screen bg-background text-foreground">
      <div className="mx-auto max-w-[1120px] px-4 sm:px-8 lg:px-[54px]">
        <Header
          locale={locale}
          onLocaleChange={setLocale}
          theme={theme}
          onToggleTheme={() =>
            setTheme((prev) => (prev === "dark" ? "light" : "dark"))
          }
          copy={copy}
        />

        <main>
          <HeroSection locale={locale} copy={copy} />
          <FeaturesSection copy={copy.features} />
          <FaqSection copy={copy.faq} />
          <TestimonialsSection copy={copy.testimonials} />
        </main>

        <Footer copy={copy} />
      </div>
    </div>
  );
}

export default App;
