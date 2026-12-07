// EmLoad API: release catalog plus the Canary subscription.
//
// Worker variables:
//   CANARY_PRICE_ID        price_... for EmLoad Canary at $3.99/month
//   STRIPE_SECRET_KEY      secret, restricted key with Checkout, Subscriptions, Billing Portal, and Charges
//   STRIPE_WEBHOOK_SECRET  secret, signing secret for /v1/stripe/webhook
//   GITHUB_TOKEN           secret, optional, raises the GitHub rate limit
//   CANARY_DOWNLOAD_URL    optional override when Canary is not on GitHub yet

const CHANNELS_CACHE = "https://emload-api.internal/v1/channels";
const CHECKOUT_ID = "emload_canary_checkout_kmwqplrx";

export default {
  async fetch(request, env, ctx) {
    const url = new URL(request.url);
    try {
      if (request.method === "GET" && url.pathname === "/v1/channels") {
        return await channels(request, env, ctx);
      }
      if (request.method === "POST" && url.pathname === "/v1/canary/checkout") {
        return await checkout(request, env, url);
      }
      if (request.method === "GET" && url.pathname === "/v1/canary/entitlement") {
        return await entitlement(url, env);
      }
      if (request.method === "POST" && url.pathname === "/v1/canary/portal") {
        return await portal(request, env, url);
      }
      if (request.method === "GET" && url.pathname === "/v1/canary/return") {
        return page("Subscription updated", "You can return to EmLoad. This window can be closed.");
      }
      if (request.method === "GET" && url.pathname === "/v1/canary/cancelled") {
        return page("Checkout canceled", "No charge was made. Return to EmLoad to try again.");
      }
      if (request.method === "POST" && url.pathname === "/v1/stripe/webhook") {
        return await webhook(request, env);
      }
      return new Response("Not found", { status: 404 });
    } catch (error) {
      return Response.json({ message: error.message || "EmLoad API failed." }, { status: 500 });
    }
  },
};

async function checkout(request, env, url) {
  const price = required(env.CANARY_PRICE_ID, "CANARY_PRICE_ID");
  required(env.STRIPE_SECRET_KEY, "STRIPE_SECRET_KEY");
  const body = await request.json().catch(() => ({}));
  const app = body.app === "emload" ? "emload" : "emloader";
  const origin = url.origin;
  const session = await stripe(env, "POST", "/v1/checkout/sessions", {
    mode: "subscription",
    "line_items[0][price]": price,
    "line_items[0][quantity]": "1",
    success_url: `${origin}/v1/canary/return?session_id={CHECKOUT_SESSION_ID}`,
    cancel_url: `${origin}/v1/canary/cancelled`,
    client_reference_id: app,
    "metadata[tier]": "canary",
    "metadata[app]": app,
    "subscription_data[metadata][tier]": "canary",
    integration_identifier: CHECKOUT_ID,
  });
  return Response.json({ url: session.url, sessionId: session.id });
}

async function entitlement(url, env) {
  required(env.STRIPE_SECRET_KEY, "STRIPE_SECRET_KEY");
  const sessionId = url.searchParams.get("session_id") || "";
  const customerId = url.searchParams.get("customer_id") || "";
  if (sessionId) return Response.json(await entitlementForSession(env, sessionId));
  if (customerId.startsWith("cus_")) return Response.json(await entitlementForCustomer(env, customerId));
  return Response.json({ active: false, customerId: null, status: "none" });
}

async function entitlementForSession(env, sessionId) {
  if (!sessionId.startsWith("cs_")) return { active: false, customerId: null, status: "none" };
  const session = await stripe(env, "GET", `/v1/checkout/sessions/${sessionId}?expand[]=subscription`);
  const customerId = typeof session.customer === "string" ? session.customer : session.customer?.id || null;
  const subscription = session.subscription;
  const status = typeof subscription === "object" && subscription ? subscription.status : "none";
  const priceId = subscriptionPrice(subscription);
  const active = session.payment_status === "paid"
    && (status === "active" || status === "trialing")
    && (!env.CANARY_PRICE_ID || priceId === env.CANARY_PRICE_ID || subscription?.metadata?.tier === "canary");
  return { active, customerId, status };
}

async function entitlementForCustomer(env, customerId) {
  const listed = await stripe(env, "GET", `/v1/subscriptions?customer=${customerId}&status=all&limit=20`);
  const match = (listed.data || []).find((subscription) => {
    const priceId = subscriptionPrice(subscription);
    const canary = subscription.metadata?.tier === "canary" || priceId === env.CANARY_PRICE_ID;
    return canary && (subscription.status === "active" || subscription.status === "trialing");
  });
  return {
    active: Boolean(match),
    customerId,
    status: match?.status || (listed.data?.[0]?.status ?? "none"),
  };
}

function subscriptionPrice(subscription) {
  const item = subscription?.items?.data?.[0];
  const price = item?.price;
  return typeof price === "string" ? price : price?.id || null;
}

async function portal(request, env, url) {
  required(env.STRIPE_SECRET_KEY, "STRIPE_SECRET_KEY");
  const body = await request.json().catch(() => ({}));
  const customerId = body.customerId || "";
  if (!customerId.startsWith("cus_")) {
    return Response.json({ message: "A Canary subscription is required before it can be managed." }, { status: 400 });
  }
  const session = await stripe(env, "POST", "/v1/billing_portal/sessions", {
    customer: customerId,
    return_url: `${url.origin}/v1/canary/return`,
  });
  return Response.json({ url: session.url });
}

async function webhook(request, env) {
  const secret = required(env.STRIPE_WEBHOOK_SECRET, "STRIPE_WEBHOOK_SECRET");
  const raw = await request.text();
  const header = request.headers.get("stripe-signature") || "";
  if (!(await verifyStripeSignature(raw, header, secret))) {
    return new Response("Invalid signature", { status: 400 });
  }
  const event = JSON.parse(raw);
  const object = event.data?.object || {};
  if (event.type === "charge.dispute.created" || event.type === "radar.early_fraud_warning.created") {
    await cancelChargeSubscription(env, object.charge);
  } else if (event.type === "charge.refunded") {
    await cancelChargeSubscription(env, object.id);
  }
  return Response.json({ received: true });
}

async function cancelChargeSubscription(env, chargeId) {
  if (!chargeId || typeof chargeId !== "string") return;
  const charge = await stripe(env, "GET", `/v1/charges/${chargeId}`);
  let subscription = null;
  if (typeof charge.invoice === "string") {
    const invoice = await stripe(env, "GET", `/v1/invoices/${charge.invoice}`);
    subscription = invoice.subscription
      || invoice.parent?.subscription_details?.subscription
      || null;
  }
  if (subscription && typeof subscription === "object") subscription = subscription.id;
  if (typeof subscription === "string" && subscription.startsWith("sub_")) {
    await stripe(env, "DELETE", `/v1/subscriptions/${subscription}`);
  }
}

async function verifyStripeSignature(rawBody, header, secret) {
  const fields = new Map();
  for (const part of header.split(",")) {
    const separator = part.indexOf("=");
    if (separator > 0) fields.set(part.slice(0, separator), part.slice(separator + 1));
  }
  const timestamp = fields.get("t");
  const signature = fields.get("v1");
  if (!timestamp || !signature) return false;
  if (Math.abs(Date.now() / 1000 - Number(timestamp)) > 300) return false;
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"]
  );
  const mac = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(`${timestamp}.${rawBody}`));
  const hex = [...new Uint8Array(mac)].map((byte) => byte.toString(16).padStart(2, "0")).join("");
  if (hex.length !== signature.length) return false;
  let mismatch = 0;
  for (let i = 0; i < hex.length; i += 1) mismatch |= hex.charCodeAt(i) ^ signature.charCodeAt(i);
  return mismatch === 0;
}

async function stripe(env, method, path, form) {
  const body = form ? new URLSearchParams(form).toString() : undefined;
  const response = await fetch(`https://api.stripe.com${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${env.STRIPE_SECRET_KEY}`,
      ...(body ? { "Content-Type": "application/x-www-form-urlencoded" } : {}),
    },
    body,
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    throw new Error(payload.error?.message || `Stripe returned HTTP ${response.status}`);
  }
  return payload;
}

function required(value, name) {
  if (!value) throw new Error(`The Worker is missing ${name}.`);
  return value;
}

function page(title, message) {
  const html = `<!doctype html><meta charset="utf-8"><title>${title}</title>
<body style="font-family:-apple-system,sans-serif;background:#111;color:#eee;padding:48px">
<h1>${title}</h1><p>${message}</p></body>`;
  return new Response(html, { headers: { "Content-Type": "text/html; charset=utf-8" } });
}

async function channels(request, env, ctx) {
  const cache = caches.default;
  const cacheKey = new Request(CHANNELS_CACHE);
  const cached = await cache.match(cacheKey);
  if (cached) return cached;
  const body = { channels: await catalog(env) };
  const response = Response.json(body, { headers: { "Cache-Control": "public, max-age=300" } });
  ctx.waitUntil(cache.put(cacheKey, response.clone()));
  return response;
}

async function catalog(env) {
  const headers = {
    Accept: "application/vnd.github+json",
    "User-Agent": "EmLoad-API",
  };
  if (env.GITHUB_TOKEN) headers.Authorization = `Bearer ${env.GITHUB_TOKEN}`;
  const github = await fetch(
    "https://api.github.com/repos/EmTechFlagship/EmLoadServer/releases?per_page=100",
    { headers }
  );
  if (!github.ok) {
    const payload = await github.json().catch(() => ({}));
    throw new Error(payload.message || `GitHub returned HTTP ${github.status}`);
  }
  const found = { stable: null, beta: null, canary: null };
  for (const release of await github.json()) {
    if (release.draft) continue;
    const file = macPackage(release.assets || []);
    if (!file) continue;
    const tier = channel(release.tag_name || "", release.name || "");
    const entry = {
      tag: release.tag_name,
      name: release.name || "",
      assetName: file.name,
      downloadURL: file.url,
      htmlURL: release.html_url || "",
    };
    if (!found[tier] || compare(entry.tag, found[tier].tag) > 0) found[tier] = entry;
  }
  const override = (env.CANARY_DOWNLOAD_URL || "").trim();
  if (override) {
    found.canary = {
      tag: env.CANARY_TAG || "v27.3.0-canarybeta1",
      name: "EmLoad Canary",
      assetName: override.split("/").pop(),
      downloadURL: override,
      htmlURL: env.CANARY_HTML_URL || override,
    };
  }
  return found;
}

function channel(tag, name) {
  const blob = `${tag} ${name}`.toLowerCase();
  if (blob.includes("canary")) return "canary";
  if (blob.includes("beta")) return "beta";
  return "stable";
}

function macPackage(assets) {
  const files = assets.filter((asset) => {
    const name = (asset.name || "").toLowerCase();
    return name.includes("macos") && !name.includes("win")
      && (name.endsWith(".pkg") || name.endsWith(".dmg") || name.endsWith(".zip"));
  });
  for (const ext of [".pkg", ".dmg", ".zip"]) {
    const group = files.filter((asset) => asset.name.toLowerCase().endsWith(ext));
    const app = group.find((asset) => !asset.name.toLowerCase().includes("emloader")) || group[0];
    if (app) return { name: app.name, url: app.browser_download_url };
  }
  return null;
}

function compare(left, right) {
  const a = parse(left);
  const b = parse(right);
  if (a && b) {
    if (a.major !== b.major) return a.major - b.major;
    if (a.minor !== b.minor) return a.minor - b.minor;
    if (a.patch !== b.patch) return a.patch - b.patch;
    if (!a.kind && !b.kind) return 0;
    if (!a.kind) return 1;
    if (!b.kind) return -1;
    if (a.kind !== b.kind) return a.kind < b.kind ? -1 : 1;
    return a.num - b.num;
  }
  if (a) return 1;
  if (b) return -1;
  return left < right ? -1 : left > right ? 1 : 0;
}

function parse(tag) {
  const match = tag.trim().replace(/^v/i, "").match(/^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.]+))?$/);
  if (!match) return null;
  let kind = null;
  let num = 0;
  if (match[4]) {
    const cleaned = match[4].replace(/\./g, "");
    const letters = (cleaned.match(/^[A-Za-z]+/) || [""])[0].toLowerCase();
    if (!letters) return null;
    kind = letters;
    num = parseInt(cleaned.slice(letters.length) || "0", 10);
  }
  return { major: +match[1], minor: +match[2], patch: +match[3], kind, num };
}
