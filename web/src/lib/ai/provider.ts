export interface AdvisorProvider {
  id: string;
  model: string;
  /** Returns the model's answer, or throws so the caller can fall back to the rule-based advisor. */
  complete(system: string, user: string): Promise<string>;
}

const DEFAULT_MODELS: Record<string, string> = {
  openai: "gpt-4o-mini",
  openrouter: "openai/gpt-4o-mini",
  anthropic: "claude-3-5-haiku-latest",
};

const DEFAULT_BASE_URLS: Record<string, string> = {
  openai: "https://api.openai.com/v1",
  openrouter: "https://openrouter.ai/api/v1",
  anthropic: "https://api.anthropic.com/v1",
};

const TIMEOUT_MS = 20_000;
const MAX_TOKENS = 700;

/**
 * Reads the advisor provider from the environment. Returns `undefined` when no key is configured,
 * which is a supported mode: the API route then answers from the deterministic risk engine only.
 *
 * AI_PROVIDER=openai | openrouter | anthropic (default: openai when a key is present)
 * AI_API_KEY=...          AI_MODEL=...          AI_BASE_URL=... (for self-hosted or proxies)
 */
export function resolveProvider(
  env: NodeJS.ProcessEnv = process.env,
): AdvisorProvider | undefined {
  const apiKey = env.AI_API_KEY?.trim();
  if (!apiKey) return undefined;

  const id = (env.AI_PROVIDER?.trim() || "openai").toLowerCase();
  const model =
    env.AI_MODEL?.trim() || DEFAULT_MODELS[id] || DEFAULT_MODELS.openai;
  const baseUrl = (
    env.AI_BASE_URL?.trim() ||
    DEFAULT_BASE_URLS[id] ||
    DEFAULT_BASE_URLS.openai
  ).replace(/\/$/, "");

  return id === "anthropic"
    ? anthropicProvider(apiKey, baseUrl, model)
    : openAiCompatibleProvider(id, apiKey, baseUrl, model);
}

async function postJson(
  url: string,
  headers: HeadersInit,
  body: unknown,
): Promise<unknown> {
  const response = await fetch(url, {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });

  if (!response.ok) {
    // Never surface the provider body: it can echo the key or account details.
    throw new Error(`advisor provider returned ${response.status}`);
  }
  return response.json();
}

function openAiCompatibleProvider(
  id: string,
  apiKey: string,
  baseUrl: string,
  model: string,
): AdvisorProvider {
  return {
    id,
    model,
    async complete(system, user) {
      const payload = await postJson(
        `${baseUrl}/chat/completions`,
        { authorization: `Bearer ${apiKey}` },
        {
          model,
          max_tokens: MAX_TOKENS,
          temperature: 0.2,
          messages: [
            { role: "system", content: system },
            { role: "user", content: user },
          ],
        },
      );

      const content = (
        payload as { choices?: { message?: { content?: string } }[] }
      ).choices?.[0]?.message?.content;
      if (!content)
        throw new Error("advisor provider returned an empty completion");
      return content.trim();
    },
  };
}

function anthropicProvider(
  apiKey: string,
  baseUrl: string,
  model: string,
): AdvisorProvider {
  return {
    id: "anthropic",
    model,
    async complete(system, user) {
      const payload = await postJson(
        `${baseUrl}/messages`,
        { "x-api-key": apiKey, "anthropic-version": "2023-06-01" },
        {
          model,
          max_tokens: MAX_TOKENS,
          temperature: 0.2,
          system,
          messages: [{ role: "user", content: user }],
        },
      );

      const text = (
        payload as { content?: { type: string; text?: string }[] }
      ).content
        ?.filter((block) => block.type === "text")
        .map((block) => block.text ?? "")
        .join("\n")
        .trim();
      if (!text)
        throw new Error("advisor provider returned an empty completion");
      return text;
    },
  };
}
