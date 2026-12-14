/**
 * UI kit component for React projects: renders the kit's markup (styles/kit/kit.css), needs only React.
 * The kit-shell of kit.js's data-kit-shell-menu: band header, side navigation, main part.
 * Icons it draws: menu, chevron-down (the project's icon list must hold them).
 */
import { type MouseEvent, type ReactNode, useEffect, useId, useRef, useState } from "react";
import { Icon } from "./Icon";

export interface ShellLink {
  href: string;
  label: string;
  current?: boolean;
  icon?: ReactNode;
  onClick?: (e: MouseEvent<HTMLAnchorElement>) => void;
  /** Section heading the link sits under; links of one section are consecutive. None: above all sections. */
  section?: string;
  /** The section's icon, from the section's first link: give every section one, or none. */
  sectionIcon?: ReactNode;
  /** A subsection inside the section, on a rail under the section icon, that folds; links of one subsection are consecutive. */
  subsection?: string;
}

export interface NavSection {
  name: string | undefined;
  icon?: ReactNode;
  parts: { name: string | undefined; links: ShellLink[] }[];
}

/** Groups consecutive links by section, then by subsection, keeping their order. */
export function navSections(links: ShellLink[]): NavSection[] {
  const out: NavSection[] = [];
  for (const l of links) {
    let s = out[out.length - 1];
    if (!s || s.name !== l.section) out.push((s = { name: l.section, icon: l.sectionIcon, parts: [] }));
    let p = s.parts[s.parts.length - 1];
    if (!p || p.name !== l.subsection) s.parts.push((p = { name: l.subsection, links: [] }));
    p.links.push(l);
  }
  return out;
}

/**
 * An app with sections: the band header (title, then actions such as ThemeToggle), the navigation at the
 * side (behind a menu button on a narrow screen: a link or Escape closes it) and the main part. Links
 * with a section go under a heading that folds them; a subsection sits on a rail under the section
 * icon and folds too, showing its number of links while folded.
 * navFooter (a settings button, the signed-in account) sits at the end of the navigation and stays
 * in view at the bottom of the window.
 */
export function AppShell({ title, links, actions, children, navLabel = "Sections", mainId = "main", navFooter }: { title: ReactNode; links: ShellLink[]; actions?: ReactNode; children: ReactNode; navLabel?: string; mainId?: string; navFooter?: ReactNode }) {
  const [open, setOpen] = useState(false);
  const navId = useId();
  const button = useRef<HTMLButtonElement>(null);
  useEffect(() => {
    if (!open) return;
    const esc = (e: KeyboardEvent) => {
      if (e.key !== "Escape" || e.defaultPrevented) return;
      e.preventDefault();
      setOpen(false);
      button.current?.focus();
    };
    document.addEventListener("keydown", esc);
    return () => document.removeEventListener("keydown", esc);
  }, [open]);
  const pick = () => setOpen(false);
  return (
    <div className="kit-shell">
      <a className="kit-skip" href={"#" + mainId}>
        Skip to content
      </a>
      <header className="kit-header kit-header--band">
        <div className="kit-container">
          <p className="kit-header__title">{title}</p>
          <div className="kit-row">
            {actions}
            <button aria-controls={navId} aria-expanded={open} aria-label="Menu" className="kit-btn kit-btn--ghost kit-btn--icon kit-shell__menu" onClick={() => setOpen((o) => !o)} ref={button} type="button">
              <Icon name="menu" />
            </button>
          </div>
        </div>
      </header>
      <nav aria-label={navLabel} className={"kit-shell__nav kit-nav" + (open ? " is-open" : "")} id={navId}>
        {navSections(links).map((s, i) =>
          s.name === undefined ? <NavLinks key={"top" + i} links={s.parts.flatMap((p) => p.links)} onPick={pick} /> : <ShellSection key={s.name} onPick={pick} section={s} />,
        )}
        {navFooter ? <div className="kit-shell__nav-foot">{navFooter}</div> : null}
      </nav>
      <main className="kit-shell__main kit-container" id={mainId} tabIndex={-1}>
        {children}
      </main>
    </div>
  );
}

function NavLinks({ links, onPick }: { links: ShellLink[]; onPick: () => void }) {
  return (
    <>
      {links.map((l) => (
        <a
          aria-current={l.current ? "page" : undefined}
          className="kit-nav__item"
          href={l.href}
          key={l.href}
          onClick={(e) => {
            onPick();
            l.onClick?.(e);
          }}
        >
          {l.icon}
          {l.label}
        </a>
      ))}
    </>
  );
}

/**
 * One subsection: a fold button on the rail (chevron, name, and the number of links while folded) and
 * its links. It opens by itself when the current link moves into it, so the marked link never hides
 * behind a fold the person did not just make.
 */
function ShellPart({ name, links, onPick }: { name: string; links: ShellLink[]; onPick: () => void }) {
  const [folded, setFolded] = useState(false);
  const id = useId();
  const current = links.some((l) => l.current);
  useEffect(() => {
    if (current) setFolded(false);
  }, [current]);
  return (
    <div className="kit-nav__part kit-nav__part--rail">
      <button aria-controls={id} aria-expanded={!folded} className="kit-nav__subtoggle" onClick={() => setFolded((f) => !f)} type="button">
        <span className="kit-nav__chevron">
          <Icon name="chevron-down" />
        </span>
        {name}
        {folded ? (
          <span className="kit-nav__count">
            {links.length}
            <span className="kit-sr-only">{links.length === 1 ? " link" : " links"}</span>
          </span>
        ) : null}
      </button>
      <div className="kit-nav__links" hidden={folded} id={id}>
        <NavLinks links={links} onPick={onPick} />
      </div>
    </div>
  );
}

/** One section: a heading button that folds and opens its links. */
function ShellSection({ section, onPick }: { section: NavSection; onPick: () => void }) {
  const [folded, setFolded] = useState(false);
  const id = useId();
  const shown = !folded;
  return (
    <div aria-labelledby={id} className="kit-nav__section" role="group">
      <button aria-controls={id + "-links"} aria-expanded={shown} className="kit-nav__heading" id={id} onClick={() => setFolded((f) => !f)} type="button">
        {section.icon}
        {section.name}
        <span className="kit-nav__chevron">
          <Icon name="chevron-down" />
        </span>
      </button>
      <div className="kit-nav__links" hidden={!shown} id={id + "-links"}>
        {section.parts.map((p, i) =>
          p.name === undefined ? (
            <div className="kit-nav__part" key={"part" + i}>
              <NavLinks links={p.links} onPick={onPick} />
            </div>
          ) : (
            <ShellPart key={p.name} links={p.links} name={p.name} onPick={onPick} />
          ),
        )}
      </div>
    </div>
  );
}
