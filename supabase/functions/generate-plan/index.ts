import { isUuid, json, requestObject, supabaseRpc, uuidV7 } from "../_shared/http.ts";
import { FakeLlmProvider, type LlmProvider, OpenAiCompatibleProvider, type PlanInput } from "./provider.ts";
import { validatePlan } from "./validation.ts";

function inputFrom(body: Record<string, unknown>): PlanInput | null {
  const { title, category, completion_criteria, deadline, current_progress = "" } = body;
  if (typeof title !== "string" || !title.trim() || title.length > 160 ||
      typeof category !== "string" || category.length > 80 ||
      typeof completion_criteria !== "string" || !completion_criteria.trim() || completion_criteria.length > 1500 ||
      typeof deadline !== "string" || !/^\d{4}-\d{2}-\d{2}$/.test(deadline) ||
      typeof current_progress !== "string" || current_progress.length > 2000) return null;
  return { title, category, completion_criteria, deadline, current_progress };
}

function createProvider(): LlmProvider | null {
  if (Deno.env.get("LLM_PROVIDER") === "fake") return new FakeLlmProvider();
  const endpoint = Deno.env.get("LLM_API_URL");
  const key = Deno.env.get("LLM_API_KEY");
  const model = Deno.env.get("LLM_MODEL");
  if (!endpoint || !key || !model) return null;
  try {
    const url = new URL(endpoint);
    return url.protocol === "https:" ? new OpenAiCompatibleProvider(model, url, key) : null;
  } catch {
    return null;
  }
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const auth = req.headers.get("Authorization");
  if (!auth?.startsWith("Bearer ")) return json({ error: "unauthorized" }, 401);
  let body: Record<string, unknown>;
  try {
    body = await requestObject(req);
  } catch {
    return json({ error: "invalid_body" }, 400);
  }
  const input = inputFrom(body);
  if (!input || !isUuid(body.goal_id)) return json({ error: "invalid_input" }, 400);
  const provider = createProvider();
  if (!provider) return json({ error: "provider_not_configured" }, 503);

  const id = uuidV7();
  try {
    const reserved = await supabaseRpc("reserve_plan_generation", auth, {
      request_id: id, target_goal: body.goal_id, provider_name: provider.name, model_name: provider.model,
    });
    if (!reserved.ok) return json({ error: "generation_not_available" }, reserved.status);
    if (await reserved.json() !== true) return json({ error: "generation_limit" }, 429);
  } catch {
    return json({ error: "quota_unavailable" }, 503);
  }

  const started = performance.now();
  let result: "provider_failed" | "invalid_output" | "valid" = "provider_failed";
  let tokens: { inputTokens?: number; outputTokens?: number } = {};
  try {
    const response = await provider.generatePlan(input);
    tokens = response;
    result = "invalid_output";
    const plan = validatePlan(response.output);
    result = "valid";
    return json({ ...plan, provider: provider.name });
  } catch {
    return json({ error: result }, 502);
  } finally {
    try {
      const logged = await supabaseRpc("finish_plan_generation", "", {
        request_id: id, result, elapsed_ms: Math.round(performance.now() - started),
        input_count: tokens.inputTokens ?? null, output_count: tokens.outputTokens ?? null,
      }, true);
      if (!logged.ok) console.error("Failed to update generation log", logged.status);
    } catch {
      console.error("Failed to update generation log");
    }
  }
});
