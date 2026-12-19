import { notFound } from "next/navigation";
import { PaceScreen } from "../components/pace-screen";
import { resolveRoute, type Query } from "../routes";

export default async function PlannerPage({ params, searchParams }: {
  params: Promise<{ screen: string[] }>;
  searchParams: Promise<Query>;
}) {
  const { screen } = await params;
  const route = resolveRoute(screen, await searchParams);
  if (!route) notFound();
  return <PaceScreen route={route} />;
}
