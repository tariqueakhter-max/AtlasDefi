import { formatUnits, parseUnits } from "viem";

export function formatAmount(
  value: bigint,
  decimals: number,
  maximumFractionDigits = 2,
): string {
  const asNumber = Number(formatUnits(value, decimals));
  return asNumber.toLocaleString("en-US", {
    maximumFractionDigits,
    minimumFractionDigits: 2,
  });
}

export function toNumber(value: bigint, decimals: number): number {
  return Number(formatUnits(value, decimals));
}

/** Parses user input, returning `undefined` for anything that is not a positive amount. */
export function parseAmount(
  input: string,
  decimals: number,
): bigint | undefined {
  const trimmed = input.trim();
  if (!/^\d*\.?\d*$/.test(trimmed) || trimmed === "" || trimmed === ".")
    return undefined;
  try {
    const parsed = parseUnits(trimmed, decimals);
    return parsed > 0n ? parsed : undefined;
  } catch {
    return undefined;
  }
}

export function formatPercent(value: number, digits = 1): string {
  return `${value >= 0 ? "" : "−"}${Math.abs(value).toFixed(digits)}%`;
}
