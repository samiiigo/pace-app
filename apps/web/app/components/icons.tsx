import type { SVGProps } from "react";

export type IconName = "today" | "inbox" | "calendar" | "settings" | "play" | "pause" | "check" | "chevron" | "clock" | "refresh" | "plus" | "book" | "chart" | "code" | "close" | "alert" | "arrow" | "sun" | "moon" | "download" | "history" | "search" | "external" | "school" | "trash" | "user" | "logout";
const paths: Record<IconName, React.ReactNode> = {
 user: <><circle cx="12" cy="8" r="3.5"/><path d="M4.5 20v-1a7.5 7.5 0 0 1 15 0v1"/></>,
 logout: <><path d="M10 4H5v16h5M10 12h10m-4-4 4 4-4 4"/></>,
 search: <><circle cx="10.8" cy="10.8" r="6.3"/><path d="m15.5 15.5 5 5"/></>,
 history: <><path d="M3 12a9 9 0 1 1 2.6 6.4M3 12V5m0 7h7"/><path d="M12 7v5l4 2"/></>,
 external: <><path d="M14 4h6v6m0-6-9 9M19 13v6H5V5h6"/></>,
 school: <><path d="m2 9 10-5 10 5-10 5L2 9Zm4 2v6l6 3 6-3v-6m4-2v7"/></>,
 trash: <><path d="M4 7h16M9 7V4h6v3m3 0-1 14H7L6 7m4 4v6m4-6v6"/></>,
 download: <path d="M12 3v12m-4-4 4 4 4-4M5 16v4h14v-4"/>,
 today: <><rect x="3" y="3" width="18" height="18" rx="5"/><path d="M8 12l3 3 5-6"/></>,
 inbox: <><rect x="3" y="4" width="18" height="16" rx="3"/><path d="M3 13h5l2 3h4l2-3h5"/></>,
 calendar: <><rect x="3" y="5" width="18" height="16" rx="3"/><path d="M7 3v4M17 3v4M3 10h18M8 14h2m4 0h2m-8 3h2"/></>,
 settings: <><circle cx="12" cy="12" r="3"/><path d="M12 2v3m0 14v3M2 12h3m14 0h3M5 5l2 2m10 10 2 2M5 19l2-2M17 7l2-2"/><circle cx="12" cy="12" r="8"/></>,
 play: <path d="m9 5 11 7-11 7z" fill="currentColor" stroke="none"/>,
 pause: <><path d="M9 5v14M15 5v14" strokeWidth="4"/></>,
 check: <path d="m5 12 4 4L19 6"/>,
 chevron: <path d="m9 6 6 6-6 6"/>,
 clock: <><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></>,
 refresh: <><path d="M20 7v5h-5M4 17v-5h5"/><path d="M5 9a8 8 0 0 1 13-4l2 3M4 16l2 3a8 8 0 0 0 13-4"/></>,
 plus: <path d="M12 5v14M5 12h14"/>,
 book: <><path d="M4 5h5l3 2 3-2h5v14h-5l-3 2-3-2H4zM12 7v14"/></>,
 chart: <><path d="M4 4v16h16M8 16v-4m4 4V8m4 8v-6"/></>,
 code: <><path d="m8 6-6 6 6 6m8-12 6 6-6 6m-2-15-4 18"/></>,
 close: <path d="m6 6 12 12M18 6 6 18"/>,
 alert: <><path d="m12 3 10 18H2zM12 9v4m0 4v.1"/></>,
 arrow: <path d="M5 12h14m-6-6 6 6-6 6"/>,
 sun: <><circle cx="12" cy="12" r="4"/><path d="M12 2v2m0 16v2M2 12h2m16 0h2M5 5l2 2m10 10 2 2M5 19l2-2M17 7l2-2"/></>,
 moon: <path d="M20 15A9 9 0 0 1 9 4a9 9 0 1 0 11 11Z"/>,
};
export function Icon({ name, ...props }: SVGProps<SVGSVGElement> & { name: IconName }) {
 return <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" {...props}>{paths[name]}</svg>;
}
