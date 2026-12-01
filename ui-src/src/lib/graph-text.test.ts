import { describe, expect, it } from "vitest";
import type { GraphView } from "./api";
import { checkText, deviceText, graphStateText, graphWaiting, normalizeGraphView, registrationRows } from "./graph-text";

function view(over: Partial<GraphView["status"]> = {}, extra: Partial<GraphView> = {}): GraphView {
  return normalizeGraphView({
    status: { wanted: true, configured: true, tenantOk: true, clientOk: true, signedIn: false, account: "", name: "", signedInAt: "", otherApp: false, missing: [], ...over },
    registration: {
      supportedAccounts: "single tenant",
      platform: "Mobile and desktop applications",
      redirectUri: "http://localhost/auth/graph",
      publicClientFlows: "Yes",
      clientSecret: "None",
      permissionType: "delegated",
      permissions: ["Sites.Read.All", "Mail.Read"],
      adminConsent: "admin",
      licence: "Copilot",
      cloud: "global",
    },
    settings: { route: "chat-api", retrieval: "off", signInMethod: "browser", timeZone: "Europe/Amsterdam" },
    device: null,
    browserPending: false,
    consentPending: false,
    note: "",
    ...extra,
  });
}

describe("graphStateText", () => {
  it("asks for the ids first, then for a use, then for the sign-in", () => {
    expect(graphStateText(view({ tenantOk: false }))).toContain("enter the Tenant ID and Client ID");
    expect(graphStateText(view({ wanted: false }))).toContain("Not in use");
    expect(graphStateText(view())).toBe("Not signed in.");
  });
  it("names the account and the permissions still missing", () => {
    expect(graphStateText(view({ signedIn: true, account: "ada@contoso.example" }))).toBe("Signed in as ada@contoso.example.");
    expect(graphStateText(view({ signedIn: true, account: "ada@contoso.example", missing: ["Mail.Read"] }))).toContain("not granted: Mail.Read");
  });
  it("says a sign-in of another app registration needs a new sign-in", () => {
    expect(graphStateText(view({ otherApp: true }))).toContain("another tenant or app registration");
  });
});

describe("normalizeGraphView", () => {
  it("turns a single permission sent as text into a list", () => {
    const v = view();
    const one = normalizeGraphView({ ...v, registration: { ...v.registration, permissions: "Files.Read.All" as unknown as string[] } });
    expect(one.registration.permissions).toEqual(["Files.Read.All"]);
  });
});

describe("registrationRows and the device code", () => {
  it("offers the redirect URI and the permissions to copy", () => {
    const rows = registrationRows(view());
    expect(rows.find((r) => r.label === "Redirect URI")?.copy).toBe("http://localhost/auth/graph");
    expect(rows.find((r) => r.label === "Permissions")?.copy).toBe("Sites.Read.All Mail.Read");
  });
  it("shows the code and the address, and keeps asking while a sign-in runs", () => {
    const d = { userCode: "ABCD-EFGH", verificationUri: "https://microsoft.com/devicelogin", expiresAt: "2026-12-01T10:15:00Z" };
    expect(deviceText(d)).toContain("enter the code ABCD-EFGH");
    expect(graphWaiting(view({}, { device: d }))).toBe(true);
    expect(graphWaiting(view({ signedIn: true }, { device: d }))).toBe(false);
    expect(checkText({ name: "Chat API", ok: false, text: "403" })).toBe("Chat API: failed. 403");
    // A sign-in without every permission never reads "works".
    expect(checkText({ name: "Sign-in", ok: false, state: "incomplete", text: "missing: Mail.Read" })).toBe("Sign-in: incomplete. missing: Mail.Read");
  });
});
