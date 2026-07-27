export const FEATURE_FLAGS = {
  newCheckout: false,
  betaDashboard: false,
  darkModeToggle: true,
} as const;

export type FeatureFlag = keyof typeof FEATURE_FLAGS;

export function isEnabled(flag: FeatureFlag): boolean {
  return FEATURE_FLAGS[flag];
}
