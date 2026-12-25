import type { Assignment } from "./planner";

export type StudyGuide = {
  summary: string;
  complexity: number;
  rationale: string;
  concepts: string[];
  example: string;
  missing: string[];
};

export function studySource(item: Assignment) {
  return [item.instructions, item.notes && "Study material:\n" + item.notes].filter(Boolean).join("\n\n");
}

function shorten(text: string) {
  return text.length <= 200 ? text : text.slice(0, 199).replace(/\s+\S*$/, "") + "…";
}

function preparation(text: string) {
  if (/\b(screen ?grab|screenshot|screen ?shot)\b/i.test(text))
    return ["Capture the requested proof of completion. If you need to complete a form first, save its confirmation screen before closing the page.",
      "On Mac, press Shift + Command + 4 and drag over the confirmation. On Windows, press Windows + Shift + S and select the area. Crop out responses, unrelated tabs and personal information.",
      "Open the saved image and check that the confirmation is legible and follows the prompt. Upload the image to the assignment, submit and check the submission status."];
  if (/\b(presentation|present|slides|speech)\b/i.test(text))
    return ["Start with the central question and a one-sentence answer. Build each slide around one claim and a visual or quotation that supports it.",
      "Example sequence: question, context, evidence, interpretation, conclusion and references. Rehearse aloud, time each segment and verify the slides open on the presentation device."];
  if (/\b(bibliography|literature review|annotated sources|research)\b/i.test(text))
    return ["Extract the key terms from the question. Search the assigned readings for those terms and related concepts. For each source, record the author, date, title and where the evidence appears.",
      "Make an evidence table with a row for each claim and columns for source, page, method, finding and limitation. Group rows that agree or conflict, and explain what accounts for the differences."];
  if (/\b(essay|paper|argument|thesis|discuss\w*|post|reflection)\b/i.test(text))
    return ["Write a one-sentence response to the prompt. For each main point, pair a source passage with an explanation of how it supports your claim.",
      "Example outline: claim → quoted evidence and page number → interpretation → connection to the question. Check the required citation style."];
  if (/\b(code|debug|programming|implement|software|function|tests?)\b/i.test(text))
    return ["List the inputs, expected outputs and constraints. Work through a normal case, a boundary and an invalid input before coding.",
      "Example test for an inclusive range of 1–10: try 1, 5, 10 and 11. Record expected and actual outputs and explain any differences."];
  if (/\b(lab|experiment|data|graph|calculate|solve|equation)\b/i.test(text))
    return ["List the known quantities with units, the unknown and the relationship connecting them. Keep observations separate from interpretations.",
      "Example: for 60 km in 2 hours, average speed = distance ÷ time = 30 km/h. Check that multiplying the result by elapsed time recovers the distance."];
  if (/\b(quiz|exam|midterm|finals|read|study|chapter)\b/i.test(text))
    return ["Turn each topic heading into a question. Answer from memory, then check against the reading and write down what you missed.",
      "For each term, record a definition, an example and a similar term you might confuse it with. Retest the difficult ones without notes."];
  return ["Identify the requested result and the materials needed to produce it. Match each requirement to a specific part of your work.",
    "Before finishing, check the format, required files and submission instructions. Reopen the final version to verify it."];
}

export function studyGuide(item: Assignment): StudyGuide {
  if (item.guide) return item.guide;
  const text = item.title + " " + item.instructions;
  const sentences = item.instructions.trim().split(/(?<=[.!?])\s+|\n+/).map(line => line.trim()).filter(Boolean);
  const actions = requirements(item.instructions);
  const summary = (actions.length ? actions : sentences).slice(0, 2).join(" ") ||
    item.steps.slice(0, 2).map(step => step.title).join(" · ") || "Complete " + item.title + " for " + item.course + ". Check the required format and submission details.";
  const demand = /\b(synthesize|research|capstone|prove|design|implement|evaluate|thesis)\b/i.test(text) ? 3 :
    /\b(analyze|compare|explain|lab|essay|calculate|solve|exam|project)\b/i.test(text) ? 2 : 0;
  const scope = Math.max(item.steps.length, actions.length);
  const minutes = item.estimate ?? 0;
  const complexity = Math.min(10, 2 + demand + (scope >= 5 ? 2 : scope >= 2 ? 1 : 0) +
    (minutes >= 180 ? 3 : minutes >= 90 ? 2 : minutes >= 45 ? 1 : 0));
  const missing: string[] = [];
  if (!item.instructions.trim()) missing.push("Get the full prompt and grading criteria from your course.");
  if (/\b(attachment|attached|rubric|slides?|textbook|worksheet|chapter|handout|dataset|video|pdf)\b/i.test(text))
    missing.push("Check the original course for referenced readings, files and grading criteria. Only text saved in Pace is included.");
  return {
    summary: shorten(summary.replace(/\s+/g, " ")), complexity,
    rationale: [demand === 3 ? "Advanced analysis or design" : demand === 2 ? "Applied reasoning" : "Routine work",
      scope ? scope + (scope === 1 ? " action" : " actions") : "Scope unclear", minutes ? minutes + " min estimated" : ""].filter(Boolean).join(" · "),
    concepts: preparation(text), example: "", missing,
  };
}

function requirements(prompt: string) {
  const lines = prompt.split(/\n+|(?<=[.!?])\s+/).map(line => line.trim());
  return lines.filter(line => !/^if (you|we)\b/i.test(line) && /\b(write|submit|complete|prepare|design|create|read|explain|analyze|compare|solve|build|upload|present|answer|post|review|implement|run|include|show|attach|calculate|provide|must|required|do not (?:submit|include|share|upload|use)|don't (?:submit|include|share|upload|use))\b/i.test(line));
}

export function checklist(item: Assignment) {
  if (item.steps.length) return item.steps;
  if (/\b(screen ?grab|screen ?shot)\b/i.test(item.title + " " + item.instructions))
    return ["Open the requested page and capture the relevant area", "Check legibility and remove private details", "Upload the image and confirm submission"]
      .map(title => ({ title, done: false, minutes: undefined }));
  const lines = requirements(item.instructions);
  const fallback = ["Confirm the requirements for " + item.title, "Gather the materials and complete the work", "Check your work against the prompt"];
  return (lines.length ? lines : fallback).map(title => ({ title, done: false, minutes: undefined }));
}
