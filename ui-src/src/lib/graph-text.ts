import type { GraphCheck, GraphView } from "./api";

/** PowerShell sends a one-item list as the item itself: every list comes back as a list. */
function list<T>(v: T[] | T | null | undefined): T[] {
  if (Array.isArray(v)) return v;
  return v === null || v === undefined ? [] : [v];
}

/** The view as the page uses it, with every list a list. */
export function normalizeGraphView(v: GraphView): GraphView {
  return {
    ...v,
    status: { ...v.status, missing: list(v.status?.missing) },
    registration: { ...v.registration, permissions: list(v.registration?.permissions) },
  };
}

/** One line on the sign-in state, with what to do next. */
export function graphStateText(v: GraphView | null): string {
  if (!v) return "Checking...";
  const s = v.status;
  if (!s.tenantOk || !s.clientOk) return "Not set up: enter the Tenant ID and Client ID of the app registration above.";
  if (!s.wanted) return "Not in use: set How StreamHub reaches Copilot to chat-api, or turn on Search work files.";
  if (v.consentPending) return "Waiting for the admin consent page in the browser tab that opened.";
  if (v.device) return "Waiting for the sign-in with the code below.";
  if (v.browserPending && !s.signedIn) return "Waiting for the sign-in in the browser tab that opened.";
  if (s.otherApp && !s.signedIn) return "The sign-in on this computer is for another tenant or app registration: sign in again.";
  if (!s.signedIn) return "Not signed in.";
  const who = s.account || s.name || "your account";
  if (s.missing.length) return `Signed in as ${who}, but these permissions are not granted: ${s.missing.join(", ")}. Ask an admin to grant consent, then sign in again.`;
  return `Signed in as ${who}.`;
}

/** The device code step, in words. */
export function deviceText(d: NonNullable<GraphView["device"]>): string {
  const until = new Date(d.expiresAt);
  const time = Number.isNaN(until.getTime()) ? "" : ` The code is valid until ${until.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" })}.`;
  return `Open ${d.verificationUri} and enter the code ${d.userCode}.${time}`;
}

export interface RegistrationRow {
  label: string;
  value: string;
  /** Text to copy into the Entra admin center, when the value is one. */
  copy?: string;
}

/** What the app registration in Entra ID needs, row by row. */
export function registrationRows(v: GraphView): RegistrationRow[] {
  const r = v.registration;
  const perms = r.permissions.length ? r.permissions.join(", ") : "none yet: choose chat-api or turn on Search work files";
  return [
    { label: "Supported account types", value: r.supportedAccounts },
    { label: "Platform", value: r.platform },
    { label: "Redirect URI", value: r.redirectUri, copy: r.redirectUri },
    { label: "Allow public client flows", value: r.publicClientFlows },
    { label: "Client secret", value: r.clientSecret },
    { label: "Permission type", value: r.permissionType },
    { label: "Permissions", value: perms, copy: r.permissions.length ? r.permissions.join(" ") : undefined },
    { label: "Admin consent", value: r.adminConsent },
    { label: "Licence", value: r.licence },
    { label: "Cloud", value: r.cloud },
  ];
}

/** A check result line: "Chat API: works. text", "... failed. text" or "Sign-in: incomplete. text". */
export function checkText(c: GraphCheck): string {
  const word = c.state ?? (c.ok ? "works" : "failed");
  return `${c.name}: ${word}. ${c.text}`;
}

/** Whether the page keeps asking the server (a sign-in is in progress). */
export function graphWaiting(v: GraphView | null): boolean {
  if (!v) return false;
  return v.consentPending || (!v.status.signedIn && (!!v.device || v.browserPending));
}
