import { timingSafeEqual } from "node:crypto";
import { isUuid, json, record, requestObject, supabaseRpc, uuidV7 } from "../_shared/http.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);
  const secret = Deno.env.get("REVENUECAT_WEBHOOK_TOKEN");
  const appId = Deno.env.get("REVENUECAT_APP_ID");
  const environment = Deno.env.get("REVENUECAT_ENVIRONMENT") ?? "PRODUCTION";
  if (!secret || !appId) return json({ error: "webhook_not_configured" }, 503);

  const encoder = new TextEncoder();
  const expected = encoder.encode(`Bearer ${secret}`);
  const supplied = encoder.encode(req.headers.get("Authorization") ?? "");
  if (expected.byteLength !== supplied.byteLength || !timingSafeEqual(expected, supplied)) {
    return json({ error: "unauthorized" }, 401);
  }

  let event: unknown;
  try {
    event = (await requestObject(req)).event;
  } catch {
    return json({ error: "invalid_body" }, 400);
  }
  if (!record(event) || typeof event.id !== "string" || event.id.length > 128) {
    return json({ error: "invalid_event" }, 400);
  }
  if (event.app_id !== appId || event.environment !== environment) return json({ outcome: "ignored_environment" });
  const refund = event.type === "CANCELLATION" && event.cancel_reason === "CUSTOMER_SUPPORT";
  if (event.type !== "NON_RENEWING_PURCHASE" && !refund) return json({ outcome: "ignored_event" });
  if (!isUuid(event.app_user_id) || typeof event.product_id !== "string" ||
      typeof event.transaction_id !== "string" || !event.transaction_id ||
      typeof event.store !== "string" || !["PLAY_STORE", "APP_STORE"].includes(event.store) ||
      typeof event.purchased_at_ms !== "number" || !Number.isFinite(new Date(event.purchased_at_ms).valueOf())) {
    return json({ error: "invalid_purchase" }, 400);
  }

  try {
    const result = await supabaseRpc("apply_purchase_event", "", {
      event_uuid: uuidV7(),
      event_key: event.id,
      purchase_uuid: uuidV7(),
      entitlement_uuid: uuidV7(),
      buyer: event.app_user_id,
      product: event.product_id,
      purchase_store: event.store,
      purchase_environment: environment,
      transaction_key: event.transaction_id,
      original_key: typeof event.original_transaction_id === "string" ? event.original_transaction_id : null,
      purchased_on: new Date(event.purchased_at_ms).toISOString(),
      refunded: refund,
    }, true);
    if (!result.ok) return json({ error: "event_storage_unavailable" }, 503);
    return json({ outcome: await result.json() });
  } catch {
    return json({ error: "event_storage_unavailable" }, 503);
  }
});
