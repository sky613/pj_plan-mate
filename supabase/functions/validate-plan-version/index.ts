import { json, requestObject, supabaseRpc } from "../_shared/http.ts";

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
  try {
    const response = await supabaseRpc("validate_plan_version", auth, {
      target_goal: body.goal_id,
      base_version: body.base_version_id ?? null,
      proposed_version: body.version_number,
      effective_from: body.effective_from,
      blocks: body.blocks,
    });
    if (!response.ok) return json({ error: "validation_request_failed" }, response.status);
    const result = await response.json();
    return json(result, result.valid ? 200 : result.reason === "version_conflict" ? 409 : 422);
  } catch {
    return json({ error: "validation_unavailable" }, 503);
  }
});
