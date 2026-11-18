/**
 * Gulp server — gulp.the-dev.uk
 *
 *   GET  /                    landing page (static, ./public)
 *   GET  /privacy             privacy policy (static)
 *   GET  /support             support page (static)
 *   GET  /api/health          liveness check
 *   POST /api/reminder-copy   Workers AI writes today's reminder messages
 *
 * Costs nothing extra: Workers AI includes 10,000 free neurons a day, and this
 * Worker stops calling the model at DAILY_NEURON_CAP (below that) until 00:00 UTC.
 * The app then uses its built-in messages. The endpoint only accepts a small,
 * validated context object and builds the prompt itself, so it can't be used
 * as a general-purpose AI proxy.
 */

interface RateLimiter {
  limit(options: { key: string }): Promise<{ success: boolean }>;
}

interface AiBinding {
  run(model: string, input: unknown): Promise<unknown>;
}

interface KV {
  get(key: string): Promise<string | null>;
  put(key: string, value: string, options?: { expirationTtl?: number }): Promise<void>;
}

interface Env {
  ASSETS: { fetch(request: Request): Promise<Response> };
  AI: AiBinding;
  USAGE: KV;
  LIMITER?: RateLimiter;
  APP_TOKEN: string;
  AI_MODEL: string;
  NEURONS_PER_M_INPUT: string;
  NEURONS_PER_M_OUTPUT: string;
  DAILY_NEURON_CAP: string;
}

type Status = "behind" | "on_track" | "ahead" | "done";

interface CopyRequest {
  weekday: string;
  times: string[];
  status: Status;
  progressPercent: number;
  goalLiters: number;
  hotDay: boolean;
  streakDays: number;
}

interface Message {
  title: string;
  body: string;
}

interface ChatResult {
  choices?: { message?: { content?: string | null } }[];
  response?: string | object;
  usage?: { prompt_tokens?: number; completion_tokens?: number };
}

const STATUSES: Status[] = ["behind", "on_track", "ahead", "done"];
const MAX_TOKENS = 600;

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);

    if (url.pathname === "/api/health") {
      return json({ ok: true, model: env.AI_MODEL });
    }

    if (url.pathname === "/api/reminder-copy") {
      if (request.method !== "POST") return json({ error: "Use POST" }, 405);
      return reminderCopy(request, env);
    }

    if (url.pathname.startsWith("/api/")) return json({ error: "Not found" }, 404);
    return env.ASSETS.fetch(request);
  },
};

async function reminderCopy(request: Request, env: Env): Promise<Response> {
  const token = request.headers.get("Authorization")?.replace(/^Bearer\s+/i, "") ?? "";
  if (!env.APP_TOKEN || !(await safeEqual(token, env.APP_TOKEN))) {
    return json({ error: "Unauthorized" }, 401);
  }

  if (env.LIMITER) {
    const { success } = await env.LIMITER.limit({ key: "app" });
    if (!success) return json({ error: "Slow down" }, 429);
  }

  let input: CopyRequest;
  try {
    input = validate(await request.json());
  } catch (e) {
    return json({ error: `Bad request: ${(e as Error).message}` }, 400);
  }

  // Daily budget: stay inside Workers AI's free allocation so this never bills,
  // even on the paid Workers plan. Workers AI's allocation resets at 00:00 UTC.
  const budgetKey = `neurons:${new Date().toISOString().slice(0, 10)}`;
  const cap = Number(env.DAILY_NEURON_CAP) || 9000;
  const used = Number((await env.USAGE.get(budgetKey)) ?? 0);
  if (used >= cap) return json({ error: "Daily AI budget used, back tomorrow" }, 503);

  const count = Math.min(Math.max(input.times.length, 3), 8);
  let result: ChatResult;
  try {
    result = (await env.AI.run(env.AI_MODEL, {
      messages: [
        { role: "system", content: SYSTEM_PROMPT },
        { role: "user", content: userPrompt(input, count) },
      ],
      temperature: 1.0,
      max_tokens: MAX_TOKENS,
      chat_template_kwargs: { enable_thinking: false },
      response_format: {
        type: "json_schema",
        json_schema: { name: "reminders", strict: true, schema: RESPONSE_SCHEMA },
      },
    })) as ChatResult;
  } catch (e) {
    console.error("Workers AI error", (e as Error).message);
    return json({ error: "AI unavailable" }, 502);
  }

  // Charge the budget from actual token usage (worst case if usage is missing).
  const neurons = Math.ceil(
    ((result.usage?.prompt_tokens ?? 1000) * Number(env.NEURONS_PER_M_INPUT) +
      (result.usage?.completion_tokens ?? MAX_TOKENS) * Number(env.NEURONS_PER_M_OUTPUT)) /
      1_000_000,
  );
  await env.USAGE.put(budgetKey, String(used + neurons), { expirationTtl: 3 * 86400 });

  return parseMessages(result, count);
}

function parseMessages(result: ChatResult, count: number): Response {
  const raw = result.choices?.[0]?.message?.content ?? result.response ?? "";
  let messages: Message[] = [];
  try {
    const parsed = (typeof raw === "string" ? JSON.parse(raw) : raw) as { messages?: Message[] } | Message[];
    const list = Array.isArray(parsed) ? parsed : parsed.messages ?? [];
    messages = list
      .filter((m) => typeof m?.title === "string" && typeof m?.body === "string")
      .map((m) => ({ title: m.title.trim().slice(0, 40), body: m.body.trim() }))
      .filter((m) => m.body.includes("{amount}") && m.body.length <= 140 && m.title.length > 0);
  } catch {
    // fall through to empty
  }
  if (messages.length === 0) return json({ error: "No usable messages" }, 502);
  return json({ messages: messages.slice(0, count) });
}

const RESPONSE_SCHEMA = {
  type: "object",
  properties: {
    messages: {
      type: "array",
      items: {
        type: "object",
        properties: { title: { type: "string" }, body: { type: "string" } },
        required: ["title", "body"],
        additionalProperties: false,
      },
    },
  },
  required: ["messages"],
  additionalProperties: false,
};

const SYSTEM_PROMPT = `You are Gulp, a cheerful cartoon water droplet who lives in an iPhone hydration app.
You write push-notification reminders asking the user to drink water.
Reply with JSON only: {"messages": [{"title": "...", "body": "..."}, ...]}

Rules:
- Each item has a "title" (max 30 characters, may include one emoji) and a "body" (max 110 characters).
- Every body MUST contain the literal placeholder {amount} exactly once (the app replaces it with e.g. "500 ml").
- You may also use {left} (water still to drink today, e.g. "1.2 L"). Never write actual numbers for amounts.
- Be playful, warm and varied — puns, gentle humour, little water jokes. Never guilt-trip, nag or shame.
- No medical claims or advice. No mention of AI or being a model.
- Match the time of day for each reminder. If it's hot, mention the heat.
- If status is "behind", be encouraging; if "ahead", celebrate; if "done", be relaxed and congratulatory.
- Every item must be different. Plain text only (no markdown).`;

function userPrompt(c: CopyRequest, count: number): string {
  const lines = [
    `Write exactly ${count} reminders, one per time below, in order.`,
    `Day: ${c.weekday}`,
    `Reminder times: ${c.times.slice(0, count).join(", ")}`,
    `Progress so far today: ${c.progressPercent}% of a ${c.goalLiters.toFixed(1)} L goal (status: ${c.status})`,
    `Streak: ${c.streakDays} day(s) in a row hitting the goal`,
  ];
  if (c.hotDay) lines.push(`Weather: it's a hot day`);
  return lines.join("\n");
}

function validate(raw: unknown): CopyRequest {
  if (!raw || typeof raw !== "object") throw new Error("expected an object");
  const r = raw as Record<string, unknown>;
  const str = (v: unknown, max: number) =>
    typeof v === "string" && v.length > 0 && v.length <= max ? v.replace(/[\r\n]/g, " ") : null;
  const num = (v: unknown, lo: number, hi: number) =>
    typeof v === "number" && Number.isFinite(v) && v >= lo && v <= hi ? v : null;

  const weekday = str(r.weekday, 20);
  const times = Array.isArray(r.times) ? r.times.map((t) => str(t, 20)).filter((t): t is string => !!t) : [];
  const status = STATUSES.includes(r.status as Status) ? (r.status as Status) : null;
  const progressPercent = num(r.progressPercent, 0, 1000);
  const goalLiters = num(r.goalLiters, 0.5, 10);
  const streakDays = num(r.streakDays, 0, 3650);
  if (!weekday || times.length === 0 || times.length > 12 || !status || progressPercent == null || goalLiters == null || streakDays == null) {
    throw new Error("missing or invalid fields");
  }
  return {
    weekday,
    times,
    status,
    progressPercent: Math.round(progressPercent),
    goalLiters,
    hotDay: r.hotDay === true,
    streakDays: Math.round(streakDays),
  };
}

async function safeEqual(a: string, b: string): Promise<boolean> {
  const enc = new TextEncoder();
  const [ha, hb] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(a)),
    crypto.subtle.digest("SHA-256", enc.encode(b)),
  ]);
  const x = new Uint8Array(ha);
  const y = new Uint8Array(hb);
  let diff = 0;
  for (let i = 0; i < x.length; i++) diff |= x[i] ^ y[i];
  return diff === 0;
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}
