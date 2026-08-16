import { NextResponse } from "next/server";

import {
  AdvisorRequest,
  buildFacts,
  buildPrompts,
  deterministicAnswer,
} from "@/lib/ai/advisor";
import { resolveProvider } from "@/lib/ai/provider";

const MAX_QUESTION_LENGTH = 500;

interface AdvisorResponseBody {
  answer: string;
  /** "model" when an AI provider answered, "rules" when the deterministic advisor did. */
  source: "model" | "rules";
  model?: string;
  /** Present when a configured provider failed and the rule-based answer was used instead. */
  degraded?: string;
  facts: ReturnType<typeof buildFacts>;
}

function parse(body: unknown): AdvisorRequest | { error: string } {
  if (typeof body !== "object" || body === null)
    return { error: "expected a JSON object" };
  const raw = body as Record<string, unknown>;

  const question = typeof raw.question === "string" ? raw.question.trim() : "";
  if (question.length === 0) return { error: "question is required" };
  if (question.length > MAX_QUESTION_LENGTH) {
    return {
      error: `question must be at most ${MAX_QUESTION_LENGTH} characters`,
    };
  }

  const amount =
    typeof raw.amount === "number" &&
    Number.isFinite(raw.amount) &&
    raw.amount > 0
      ? raw.amount
      : undefined;

  return {
    question,
    profileId: typeof raw.profileId === "string" ? raw.profileId : "guard",
    amount,
    assetSymbol:
      typeof raw.assetSymbol === "string"
        ? raw.assetSymbol.slice(0, 12)
        : undefined,
    chainName:
      typeof raw.chainName === "string"
        ? raw.chainName.slice(0, 40)
        : undefined,
  };
}

export async function POST(request: Request) {
  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return NextResponse.json({ error: "invalid JSON body" }, { status: 400 });
  }

  const parsed = parse(body);
  if ("error" in parsed)
    return NextResponse.json({ error: parsed.error }, { status: 400 });

  const facts = buildFacts(parsed);
  const fallback = deterministicAnswer(parsed, facts);
  const provider = resolveProvider();

  if (!provider) {
    const response: AdvisorResponseBody = {
      answer: fallback,
      source: "rules",
      facts,
    };
    return NextResponse.json(response);
  }

  const prompts = buildPrompts(parsed, facts);
  try {
    const answer = await provider.complete(prompts.system, prompts.user);
    const response: AdvisorResponseBody = {
      answer,
      source: "model",
      model: `${provider.id}/${provider.model}`,
      facts,
    };
    return NextResponse.json(response);
  } catch (error) {
    console.error("advisor provider failed", error);
    const response: AdvisorResponseBody = {
      answer: fallback,
      source: "rules",
      degraded:
        "The AI provider did not respond, so this answer comes from the risk engine.",
      facts,
    };
    return NextResponse.json(response);
  }
}

export async function GET() {
  const provider = resolveProvider();
  return NextResponse.json({
    aiConfigured: provider !== undefined,
    model: provider ? `${provider.id}/${provider.model}` : null,
  });
}
