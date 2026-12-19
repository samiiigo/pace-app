import "./globals.css";
import type { ReactNode } from "react";
import { WorkspaceProvider } from "./components/workspace";

export const metadata = { title: "Pace" };

export default function RootLayout({ children }: { children: ReactNode }) {
  return <html lang="en"><body><WorkspaceProvider>{children}</WorkspaceProvider></body></html>;
}
