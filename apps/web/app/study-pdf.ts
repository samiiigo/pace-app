import type { Content, TDocumentDefinitions } from "pdfmake/interfaces";
import type { Assignment } from "./planner";
import { checklist, studyGuide } from "./study";

export function guideDocument(item: Assignment, deadline: string): TDocumentDefinitions {
  const guide = studyGuide(item);
  const ink = "#18304a", blue = "#1463b8", muted = "#48637a";
  const content: Content[] = [
    { text: "PACE    /    STUDY GUIDE", bold: true, color: blue, characterSpacing: 1.4, fontSize: 10 },
    { text: item.title, bold: true, fontSize: 20, lineHeight: 1.1, margin: [0, 10, 0, 5] },
    { text: [item.course, deadline, item.estimate && item.estimate + " min"].filter(Boolean).join("   •   "), color: muted },
    { text: "Complexity   " + guide.complexity + "/10   ·   " + (item.guide ? "AI estimate" : "Local estimate"), bold: true, margin: [0, 16, 0, 5] },
    { columns: Array.from({ length: 10 }, (_, i) => ({
      canvas: [{ type: "rect" as const, x: 0, y: 0, w: 46, h: 6, color: i < guide.complexity ? blue : "#dae5ef" }],
    })), margin: [0, 0, 0, 8] },
    { text: guide.summary, fontSize: 12 },
    { text: guide.rationale, color: muted, fontSize: 10, margin: [0, 5, 0, 0] },
  ];
  function section(title: string, paragraphs: string[]) {
    if (!paragraphs.length) return;
    content.push({ text: title, style: "heading", headlineLevel: 1 });
    for (const text of paragraphs) content.push({ text, margin: [0, 0, 0, 4] });
  }
  section(item.guide ? "Study notes · AI suggestions" : "How to approach the task", guide.concepts);
  if (guide.example) section("Worked example", [guide.example]);
  section("Materials to gather", guide.missing);
  section("Checklist", checklist(item).map((step, index) =>
    (index + 1) + ".  " + step.title + (step.minutes ? "   ·   " + step.minutes + " min" : "") + (step.done ? "   ·   Done" : "")));
  if (item.instructions) section("Original instructions", [item.instructions]);
  if (item.notes) section("Your study material", [item.notes]);
  if (item.canvas?.url.startsWith("https://")) {
    content.push({ text: "Open original assignment in Canvas", link: item.canvas.url, color: blue, margin: [0, 12, 0, 0] });
  }
  return {
    info: { title: item.title + " • Study guide", author: "Pace" },
    pageSize: "LETTER", pageMargins: [48, 40, 48, 48], content,
    defaultStyle: { fontSize: 11, lineHeight: 1.18, color: ink },
    styles: { heading: { fontSize: 15, bold: true, color: blue, margin: [0, 10, 0, 5] } },
    pageBreakBefore: (node, following) => node.headlineLevel === 1 && following.length === 0,
    footer: (page, count) => ({
      text: "Pace   /   Study guide                                      " + page + " of " + count,
      fontSize: 9, color: muted, margin: [52, 16, 52, 0],
    }),
  };
}

export async function downloadGuide(item: Assignment, deadline: string) {
  const [pdf, fonts] = await Promise.all([import("pdfmake/build/pdfmake"), import("pdfmake/build/vfs_fonts")]);
  const filename = item.title.replace(/[^\p{L}\p{N} -]+/gu, "").slice(0, 85).trim() || "Pace";
  const document = pdf.default.createPdf(guideDocument(item, deadline), undefined, undefined, fonts.default);
  await new Promise<void>(resolve => document.download(filename + " - Study guide.pdf", resolve));
}
