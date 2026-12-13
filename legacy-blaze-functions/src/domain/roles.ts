export type Role = "owner" | "entry_operator" | "viewer";

export const PERMISSION_KEYS = [
  "canConfirmPayments",
  "canRecordReturns",
  "canRecordDiscounts",
  "canQuickAddParty",
] as const;

export type PermissionKey = (typeof PERMISSION_KEYS)[number];
export type Permissions = Record<PermissionKey, boolean>;

/** Defaults from docs/ARCHITECTURE_PLAN.md §3.1 and §6 (Q3). */
export function defaultPermissions(role: Role): Permissions {
  switch (role) {
    case "owner":
      return { canConfirmPayments: true, canRecordReturns: true, canRecordDiscounts: true, canQuickAddParty: true };
    case "entry_operator":
      return { canConfirmPayments: false, canRecordReturns: true, canRecordDiscounts: false, canQuickAddParty: true };
    case "viewer":
      return { canConfirmPayments: false, canRecordReturns: false, canRecordDiscounts: false, canQuickAddParty: false };
  }
}

export function isInvitableRole(r: unknown): r is Exclude<Role, "owner"> {
  return r === "entry_operator" || r === "viewer";
}
