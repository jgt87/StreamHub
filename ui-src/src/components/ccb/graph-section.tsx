import { useEffect, useState } from "react";
import { api, type GraphCheck, type GraphView } from "@/lib/api";
import { checkText, deviceText, graphStateText, graphWaiting, normalizeGraphView, registrationRows } from "@/lib/graph-text";
import { SettingLine, smallButtonClass } from "./settings-ui";

/** The Copilot API sign-in state, asked again every 3 seconds while a sign-in is in progress. */
function useGraph() {
  const [view, setViewState] = useState<GraphView | null>(null);
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");
  const [checks, setChecks] = useState<GraphCheck[]>([]);
  const setView = (v: GraphView) => setViewState(normalizeGraphView(v));

  const run = async (label: string, work: () => Promise<void>) => {
    setBusy(label);
    setError("");
    try {
      await work();
    } catch (e) {
      setError((e as Error).message);
    } finally {
      setBusy("");
    }
  };
  // biome-ignore lint/correctness/useExhaustiveDependencies: read once when the section opens
  useEffect(() => {
    api.graph().then(setView, (e) => setError((e as Error).message));
  }, []);
  const waiting = graphWaiting(view);
  // biome-ignore lint/correctness/useExhaustiveDependencies: setView is stable in effect
  useEffect(() => {
    if (!waiting) return;
    const t = window.setInterval(() => api.graph().then(setView, () => {}), 3000);
    return () => window.clearInterval(t);
  }, [waiting]);

  const signIn = () =>
    run("Starting the sign-in...", async () => {
      setChecks([]);
      const r = await api.graphSignIn();
      setView(r.graph);
      // design: the Microsoft sign-in opens in a new tab of the same browser, which holds the work account.
      if (r.url) window.open(r.url, "_blank", "noopener");
    });
  const signOut = () => run("Signing out...", async () => setView(await api.graphSignOut()));
  // An admin grants the permissions for the whole organisation; the answer comes back to StreamHub.
  const consent = () =>
    run("Opening admin consent...", async () => {
      const r = await api.graphConsent();
      window.open(r.url, "_blank", "noopener");
      setView(await api.graph());   // consentPending: the page keeps asking until the answer is back
    });
  const test = () =>
    run("Testing...", async () => {
      const r = await api.graphTest();
      setChecks(r.checks);
      setView(r.graph);
    });
  return { view, busy, error, checks, signIn, signOut, test, consent };
}

/** A value to paste into the Entra admin center, with a copy button that says when it worked. */
function CopyValue({ text }: { text: string }) {
  const [state, setState] = useState<"" | "copied" | "failed">("");
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(text);
      setState("copied");
    } catch {
      setState("failed");
    }
    window.setTimeout(() => setState(""), 2000);
  };
  return (
    <span className="inline-flex items-center gap-1.5">
      <button className={smallButtonClass} onClick={copy} type="button">
        Copy
      </button>
      {state && <span className="text-muted-foreground text-xs">{state === "copied" ? "Copied" : "Not copied: select the text and copy it"}</span>}
    </span>
  );
}

/** What the app registration needs, for the admin who makes it. */
function RegistrationList({ view }: { view: GraphView }) {
  return (
    <dl className="grid grid-cols-[minmax(8rem,auto)_minmax(0,1fr)] gap-x-3 gap-y-1 text-xs">
      {registrationRows(view).map((r) => (
        <div className="contents" key={r.label}>
          <dt className="text-muted-foreground">{r.label}</dt>
          <dd className="flex min-w-0 flex-wrap items-center gap-x-2 gap-y-1">
            <span className={r.copy ? "break-all font-mono" : ""}>{r.value}</span>
            {r.copy && <CopyValue text={r.copy} />}
          </dd>
        </div>
      ))}
    </dl>
  );
}

/**
 * Settings > Copilot APIs, under the fields: the sign-in to the app registration (browser or device
 * code), its test, and what the registration in Entra ID needs. No secret is asked or stored; the
 * tokens stay on this computer, sealed for the Windows user.
 */
export function GraphSection() {
  const { view, busy, error, checks, signIn, signOut, test, consent } = useGraph();
  const s = view?.status;
  const canSignIn = !busy && !!s && s.tenantOk && s.clientOk && s.wanted;
  return (
    <>
      <SettingLine
        below={
          <div className="flex flex-wrap gap-1.5">
            <button aria-disabled={!canSignIn} className={smallButtonClass} onClick={() => canSignIn && signIn()} title={canSignIn ? undefined : "Enter the Tenant ID and Client ID, and choose chat-api or Search work files first"} type="button">
              {s?.signedIn ? "Sign in again" : "Sign in"}
            </button>
            <button aria-disabled={!!busy || !s?.signedIn} className={smallButtonClass} onClick={() => !busy && s?.signedIn && test()} type="button">
              Test connection
            </button>
            <button aria-disabled={!!busy || !s?.signedIn} className={smallButtonClass} onClick={() => !busy && s?.signedIn && signOut()} type="button">
              Sign out
            </button>
          </div>
        }
        help="Sign in once with your work account; StreamHub keeps the tokens on this computer, sealed for your Windows account, and renews them itself. Test connection starts one conversation (no message) and runs one search when those are in use."
        notes={
          <>
            <div className="mt-1 text-xs" role="status">
              {busy || graphStateText(view)}
            </div>
            {view?.device && !s?.signedIn && <div className="mt-1 font-mono text-xs">{deviceText(view.device)}</div>}
            {view?.note && <div className="text-muted-foreground text-xs">{view.note}</div>}
            {checks.map((c) => (
              <div className={c.ok ? "text-xs" : "kit-error-text"} key={c.name}>
                {checkText(c)}
              </div>
            ))}
            {error && <div className="kit-error-text">{error}</div>}
          </>
        }
        title="Sign-in to the Copilot APIs"
      />
      {view && (
        <SettingLine
          below={
            <>
              <RegistrationList view={view} />
              <div className="mt-2 flex flex-wrap items-center gap-1.5">
                <button aria-disabled={!canSignIn} className={smallButtonClass} onClick={() => canSignIn && consent()} title="Opens Microsoft's admin consent page for these permissions; an admin of the organisation signs in there" type="button">
                  Grant admin consent
                </button>
              </div>
            </>
          }
          help="Give these values to the admin who creates the app registration in the Microsoft Entra admin center (App registrations > New registration). An admin can grant consent for the organisation from here."
          title="What the app registration needs"
        />
      )}
    </>
  );
}
