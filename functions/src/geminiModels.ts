/**
 * The one place that decides which Gemini model does each job.
 *
 * Name a model Google still supports: requests for a retired one are quietly sent to another model, which
 * changes the results. Shutdown dates: https://ai.google.dev/gemini-api/docs/deprecations
 */
export type GeminiTask = "photo" | "photoComparison" | "plate" | "text" | "recipe" | "brandLookup" | "chat" | "weeklyInsight";

type ThinkingLevel = "MINIMAL" | "LOW" | "MEDIUM" | "HIGH";

/** Judging portions from a picture is the hardest job, so it gets the stronger model. */
const VISION_MODEL = "gemini-3.6-flash";
const TEXT_MODEL = "gemini-3.5-flash-lite";

const TASKS: Record<GeminiTask, { model: string; thinkingLevel: ThinkingLevel }> = {
  photo: { model: VISION_MODEL, thinkingLevel: "MINIMAL" },
  // Telling whether photos show the same food needs some reasoning.
  photoComparison: { model: VISION_MODEL, thinkingLevel: "LOW" },
  plate: { model: VISION_MODEL, thinkingLevel: "LOW" },
  text: { model: TEXT_MODEL, thinkingLevel: "LOW" },
  // Amounts have to be worked out for every ingredient, and there can be twenty.
  recipe: { model: TEXT_MODEL, thinkingLevel: "MEDIUM" },
  brandLookup: { model: TEXT_MODEL, thinkingLevel: "LOW" },
  chat: { model: TEXT_MODEL, thinkingLevel: "LOW" },
  weeklyInsight: { model: TEXT_MODEL, thinkingLevel: "MINIMAL" }
};

export function geminiURL(task: GeminiTask, apiKey: string): string {
  return `https://generativelanguage.googleapis.com/v1beta/models/${TASKS[task].model}:generateContent?key=${encodeURIComponent(apiKey)}`;
}

/**
 * Settings for `generationConfig`. Thinking counts toward `maxOutputTokens`. Gemini 3 replaced `thinkingBudget`
 * with `thinkingLevel`, and ignores `temperature`.
 */
export function geminiGenerationConfig(
  task: GeminiTask,
  maxOutputTokens: number
): { maxOutputTokens: number; thinkingConfig: { thinkingLevel: ThinkingLevel } } {
  return { maxOutputTokens, thinkingConfig: { thinkingLevel: TASKS[task].thinkingLevel } };
}
