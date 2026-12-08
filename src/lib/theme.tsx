import { createContext, useCallback, useContext, useEffect, useMemo, useState } from "react";

export type ThemeMode = "light" | "dark" | "system";

type ThemeContextValue = {
  theme: ThemeMode;
  resolved: "light" | "dark";
  setTheme: (theme: ThemeMode) => void;
  glassEnabled: boolean;
  setGlassEnabled: (enabled: boolean) => void;
  powerSaving: boolean;
  setPowerSaving: (enabled: boolean) => void;
};

const ThemeContext = createContext<ThemeContextValue | null>(null);
const STORAGE_KEY = "xgram.theme";
const GLASS_KEY = "xgram.liquid-glass";
const POWER_SAVING_KEY = "xgram.power-saving";
const LEGACY_VISUAL_STYLE_KEY = "xgram.visual-style";

function applyTheme(mode: ThemeMode): "light" | "dark" {
  const prefersDark =
    typeof window !== "undefined" && window.matchMedia("(prefers-color-scheme: dark)").matches;
  const resolved = mode === "system" ? (prefersDark ? "dark" : "light") : mode;
  document.documentElement.classList.toggle("dark", resolved === "dark");
  document.documentElement.style.colorScheme = resolved;
  return resolved;
}

function applyGlass(enabled: boolean) {
  const root = document.documentElement;
  root.dataset.visualStyle = enabled ? "liquid-glass" : "classic";
  root.dataset.liquidGlass = enabled ? "on" : "off";
}

export function ThemeProvider({ children }: { children: React.ReactNode }) {
  const [theme, setThemeState] = useState<ThemeMode>("system");
  const [resolved, setResolved] = useState<"light" | "dark">("dark");
  const [glassEnabled, setGlassEnabledState] = useState(true);
  const [powerSaving, setPowerSavingState] = useState(false);

  useEffect(() => {
    const storedTheme = localStorage.getItem(STORAGE_KEY) as ThemeMode | null;
    const safeTheme: ThemeMode = ["light", "dark", "system"].includes(storedTheme ?? "")
      ? (storedTheme as ThemeMode)
      : "system";
    setThemeState(safeTheme);
    setResolved(applyTheme(safeTheme));

    // Migrate the previous three-choice appearance setting without losing the user's choice.
    const storedPowerSaving = localStorage.getItem(POWER_SAVING_KEY) === "true";
    setPowerSavingState(storedPowerSaving);
    const storedGlass = localStorage.getItem(GLASS_KEY);
    const legacyStyle = localStorage.getItem(LEGACY_VISUAL_STYLE_KEY);
    const enabled = !storedPowerSaving && (storedGlass === null ? legacyStyle !== "classic" : storedGlass === "true");
    setGlassEnabledState(enabled);
    applyGlass(enabled);
  }, []);

  useEffect(() => {
    const media = window.matchMedia("(prefers-color-scheme: dark)");
    const listener = () => {
      if (theme === "system") setResolved(applyTheme("system"));
    };
    media.addEventListener("change", listener);
    return () => media.removeEventListener("change", listener);
  }, [theme]);

  const setTheme = useCallback((next: ThemeMode) => {
    localStorage.setItem(STORAGE_KEY, next);
    setThemeState(next);
    setResolved(applyTheme(next));
  }, []);

  const setGlassEnabled = useCallback((enabled: boolean) => {
    if (powerSaving && enabled) return;
    localStorage.setItem(GLASS_KEY, String(enabled));
    setGlassEnabledState(enabled);
    applyGlass(enabled);
  }, [powerSaving]);

  const setPowerSaving = useCallback((enabled: boolean) => {
    localStorage.setItem(POWER_SAVING_KEY, String(enabled));
    setPowerSavingState(enabled);
    if (enabled) {
      localStorage.setItem(GLASS_KEY, "false");
      setGlassEnabledState(false);
      applyGlass(false);
    }
  }, []);

  const value = useMemo(
    () => ({ theme, resolved, setTheme, glassEnabled, setGlassEnabled, powerSaving, setPowerSaving }),
    [theme, resolved, setTheme, glassEnabled, setGlassEnabled, powerSaving, setPowerSaving],
  );
  return <ThemeContext.Provider value={value}>{children}</ThemeContext.Provider>;
}

export function useTheme() {
  const ctx = useContext(ThemeContext);
  if (!ctx) throw new Error("useTheme must be used inside ThemeProvider");
  return ctx;
}
