import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

type JsonRecord = Record<string, unknown>;

const uuidPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const referencePattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const apiBaseUrl = "https://wire-api.makylegacy.com/api/v1";

function jsonResponse(status: number, body: JsonRecord) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

function object(value: unknown): JsonRecord | null {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? (value as JsonRecord)
    : null;
}

function constantTimeEqual(left: string, right: string) {
  if (left.length !== right.length) return false;
  let difference = 0;
  for (let index = 0; index < left.length; index += 1) {
    difference |= left.charCodeAt(index) ^ right.charCodeAt(index);
  }
  return difference === 0;
}

Deno.serve(async (request) => {
  if (request.method !== "POST") {
    return jsonResponse(405, { error: "Method not allowed." });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const apiKey = Deno.env.get("MAKYPAY_API_KEY");
  const apiSecret = Deno.env.get("MAKYPAY_API_SECRET");
  const internalSecret = Deno.env.get("MAKYPAY_SERVER_CALLBACK_SECRET");
  if (!supabaseUrl || !serviceRoleKey || !apiKey || !apiSecret || !internalSecret) {
    console.error("MakyPay webhook environment is incomplete.");
    return jsonResponse(503, { error: "Payment verification is not configured." });
  }

  let body: JsonRecord;
  try {
    const parsed: unknown = await request.json();
    const parsedObject = object(parsed);
    if (!parsedObject) return jsonResponse(400, { error: "Invalid request body." });
    body = parsedObject;
  } catch {
    return jsonResponse(400, { error: "Invalid JSON request body." });
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  if (body.action === "cancel_order") {
    const suppliedSecret = request.headers.get("X-TechBridge-Internal-Key") ?? "";
    const reference = body.reference;
    if (
      !constantTimeEqual(suppliedSecret, internalSecret) ||
      typeof reference !== "string" ||
      !referencePattern.test(reference)
    ) {
      return jsonResponse(401, { error: "Unauthorized payment operation." });
    }

    const { error } = await supabase.rpc("cancel_lms_payment_order", {
      p_reference: reference,
    });
    if (error) {
      console.error("Failed to cancel an unstarted MakyPay order.", error.code);
      return jsonResponse(502, { error: "Payment order cancellation failed." });
    }
    return jsonResponse(200, { cancelled: true });
  }

  const eventType = body.event_type;
  const webhookTransaction = object(body.transaction);
  const transactionId = webhookTransaction?.uuid;
  const reference = webhookTransaction?.reference;
  if (
    typeof eventType !== "string" ||
    !eventType.startsWith("collection.") ||
    typeof transactionId !== "string" ||
    !uuidPattern.test(transactionId) ||
    typeof reference !== "string" ||
    !referencePattern.test(reference)
  ) {
    return jsonResponse(400, { error: "Invalid collection event." });
  }

  const { data: payment, error: paymentError } = await supabase
    .from("lms_course_payments")
    .select("reference")
    .eq("reference", reference)
    .maybeSingle();
  if (paymentError) {
    console.error("Could not find the matching TechBridge payment.", paymentError.code);
    return jsonResponse(502, { error: "Payment lookup failed." });
  }
  if (!payment) return jsonResponse(200, { received: true, ignored: true });

  let providerResponse: Response;
  try {
    providerResponse = await fetch(
      `${apiBaseUrl}/transactions/${encodeURIComponent(transactionId)}`,
      {
        headers: {
          Authorization: `Basic ${btoa(`${apiKey}:${apiSecret}`)}`,
          Accept: "application/json",
        },
        signal: AbortSignal.timeout(15000),
      },
    );
  } catch (error) {
    console.error("MakyPay transaction verification request failed.", error);
    return jsonResponse(502, { error: "MakyPay verification is temporarily unavailable." });
  }
  if (!providerResponse.ok) {
    console.error("MakyPay transaction lookup returned HTTP", providerResponse.status);
    return jsonResponse(502, { error: "MakyPay transaction could not be verified." });
  }

  let providerPayload: unknown;
  try {
    providerPayload = await providerResponse.json();
  } catch {
    return jsonResponse(502, { error: "MakyPay returned an invalid transaction response." });
  }
  const responseObject = object(providerPayload);
  const data = object(responseObject?.data);
  const transaction = object(data?.transaction);
  if (
    responseObject?.status !== "success" ||
    transaction?.uuid !== transactionId ||
    transaction?.reference !== reference
  ) {
    console.error("MakyPay transaction identity did not match the webhook.");
    return jsonResponse(409, { error: "MakyPay transaction identity did not match." });
  }

  const status =
    typeof transaction.status === "string" ? transaction.status.toLowerCase() : "";
  if (status === "sandbox") {
    const { error } = await supabase.rpc("process_lms_makypay_payment", {
      p_reference: reference,
      p_transaction_id: transactionId,
      p_provider_reference:
        typeof transaction.provider_reference === "string"
          ? transaction.provider_reference
          : null,
      p_status: "cancelled",
      p_net_amount: null,
      p_currency: null,
    });
    if (error) {
      console.error("Could not close the sandbox MakyPay order.", error.code);
      return jsonResponse(502, { error: "Sandbox payment could not be recorded." });
    }
    return jsonResponse(200, { received: true, sandbox: true });
  }
  if (!["completed", "failed", "cancelled"].includes(status)) {
    return jsonResponse(200, { received: true, pending: true });
  }

  const amount = object(transaction.amount);
  const details = object(data?.details);
  const netAmount = transaction.net_amount ?? details?.net_amount;
  const currency = amount?.currency;
  if (
    status === "completed" &&
    (!Number.isSafeInteger(netAmount) || typeof currency !== "string")
  ) {
    console.error("MakyPay completed transaction lacks verified amount details.");
    return jsonResponse(502, { error: "MakyPay payment amount could not be verified." });
  }

  const providerReference =
    typeof transaction.provider_reference === "string"
      ? transaction.provider_reference
      : null;
  const { error: processError } = await supabase.rpc("process_lms_makypay_payment", {
    p_reference: reference,
    p_transaction_id: transactionId,
    p_provider_reference: providerReference,
    p_status: status,
    p_net_amount: Number.isSafeInteger(netAmount) ? netAmount : null,
    p_currency: typeof currency === "string" ? currency : null,
  });
  if (processError) {
    console.error("Atomic MakyPay payment processing failed.", processError.code);
    return jsonResponse(502, { error: "Payment completion could not be recorded." });
  }

  return jsonResponse(200, { received: true, status });
});
