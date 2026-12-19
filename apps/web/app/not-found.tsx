import Link from "next/link";

export default function NotFound() {
  return <main className="standalone stack">
    <h1>Page not found</h1>
    <Link className="secondary-button" href="/today">Open Today</Link>
  </main>;
}
