import "./globals.css";
import type { ReactNode } from "react";
import { AuthGate } from "./components/auth";

export const metadata = { title: "Pace" };

export default function RootLayout({ children }: { children: ReactNode }) {
  return <html lang="en"><body><AuthGate>{children}</AuthGate></body></html>;
}
