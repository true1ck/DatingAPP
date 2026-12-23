// The same OFL files the app ships, served from our own origin: no request
// leaves for a font service.
import localFont from "next/font/local";

const sans = localFont({
  src: "../../mobile/assets/fonts/Geist-Variable.ttf",
  weight: "100 900",
  variable: "--font-geist",
  display: "swap",
});

const serif = localFont({
  src: [
    { path: "../../mobile/assets/fonts/InstrumentSerif-Regular.ttf", weight: "400", style: "normal" },
    { path: "../../mobile/assets/fonts/InstrumentSerif-Italic.ttf", weight: "400", style: "italic" },
  ],
  variable: "--font-instrument",
  display: "swap",
});

export const fontVariables = `${sans.variable} ${serif.variable}`;
