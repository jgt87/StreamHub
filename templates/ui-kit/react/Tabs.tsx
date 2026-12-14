/**
 * UI kit components for React projects: render the kit's markup (styles/kit/kit.css), need only React.
 * Adapted from an open-source component library (MIT licence; see ../LICENSE-kokonutui.txt).
 */
import { useLayoutEffect, useRef, useState } from "react";

/** Where the selected button is, for the sliding indicator. */
function useIndicator(index: number) {
  const group = useRef<HTMLDivElement>(null);
  const [box, setBox] = useState({ left: 0, width: 0 });
  useLayoutEffect(() => {
    const measure = () => {
      const el = group.current?.querySelectorAll<HTMLButtonElement>("button")[index];
      if (el) setBox({ left: el.offsetLeft, width: el.offsetWidth });
    };
    measure();
    window.addEventListener("resize", measure);
    // Also when the group itself changes size: drawn first in a closed dialog or panel, its buttons
    // measure 0 wide, and the indicator stays empty until the panel opens and this fires.
    const observer = typeof ResizeObserver === "undefined" ? null : new ResizeObserver(measure);
    if (group.current) observer?.observe(group.current);
    return () => {
      window.removeEventListener("resize", measure);
      observer?.disconnect();
    };
  }, [index]);
  return {
    group,
    style: { width: box.width, transform: `translateX(${box.left}px)` },
    // The tab underline is 100px wide in kit.css and scaled to the tab: it moves by transform, never by width.
    lineStyle: { transform: `translateX(${box.left}px) scaleX(${box.width / 100})` },
  };
}

type Group = React.RefObject<HTMLDivElement | null>;

// The arrow keys each group answers, as a step: tabs go left and right, a radio group also up and down.
const ROW_STEPS = new Map([["ArrowRight", 1], ["ArrowLeft", -1]]);
const GRID_STEPS = new Map([...ROW_STEPS, ["ArrowDown", 1], ["ArrowUp", -1]]);

/** The index of the focused button among the group's buttons that match, or -1. */
const focusedIndex = (group: Group, selector: string) =>
  Array.from(group.current?.querySelectorAll<HTMLButtonElement>(selector) ?? []).indexOf(document.activeElement as HTMLButtonElement);

/** The index a key moves to among count buttons: a step (wrapping), Home to the first, End to the last; -1 for any other key. */
function keyTarget(key: string, from: number, count: number, steps: Map<string, number>) {
  const step = steps.get(key) ?? 0;
  if (step) return (from + step + count) % count;
  return key === "Home" ? 0 : key === "End" ? count - 1 : -1;
}

/** For a key that moves: chooses the button it reached (unless unavailable) and focuses it. */
function moveByKey(e: React.KeyboardEvent<HTMLDivElement>, next: number, group: Group, selector: string, disabled: number[], onChange: (i: number) => void) {
  if (next < 0) return;
  e.preventDefault();
  if (!disabled.includes(next)) onChange(next);
  group.current?.querySelectorAll<HTMLButtonElement>(selector)[next]?.focus();
}

/**
 * Tabs with a sliding underline. The arrow keys, Home and End move between them (one tab stop).
 * disabled lists the indexes of unavailable tabs: they keep their place and focus (aria-disabled) but are never selected.
 */
export function Tabs({ tabs, value, onChange, label, disabled = [] }: { tabs: string[]; value: number; onChange: (i: number) => void; label: string; disabled?: number[] }) {
  const { group, lineStyle } = useIndicator(value);
  const onKey = (e: React.KeyboardEvent<HTMLDivElement>) => {
    // From the selected tab, or from an unavailable one the arrows reached (it has focus but is not selected).
    const focused = focusedIndex(group, "button.kit-tab");
    const from = disabled.includes(focused) ? focused : value;
    moveByKey(e, keyTarget(e.key, from, tabs.length, ROW_STEPS), group, "button", disabled, onChange);
  };
  return (
    <div aria-label={label} className="kit-tabs kit-tabs--animated" onKeyDown={onKey} ref={group} role="tablist">
      {tabs.map((t, i) => (
        <button aria-disabled={disabled.includes(i) || undefined} aria-selected={i === value} className="kit-tab" key={t} onClick={() => !disabled.includes(i) && onChange(i)} role="tab" tabIndex={i === value ? 0 : -1} type="button">
          {t}
        </button>
      ))}
      <span aria-hidden="true" className="kit-tabs__indicator" style={lineStyle} />
    </div>
  );
}

/**
 * A segmented choice with a sliding background: a radiogroup of role="radio" segments (aria-checked).
 * disabled lists unavailable options (aria-disabled: focusable, never chosen).
 */
export function Segmented({ options, value, onChange, label, disabled = [] }: { options: string[]; value: number; onChange: (i: number) => void; label: string; disabled?: number[] }) {
  const { group, style } = useIndicator(value);
  // A radio group with one tab stop: the arrow keys move to the next or previous segment and choose it,
  // Home and End to the first and last; an unavailable one gets focus but is never chosen.
  const onKey = (e: React.KeyboardEvent<HTMLDivElement>) => {
    const focused = focusedIndex(group, "button[role=radio]");
    const from = focused >= 0 ? focused : value;
    moveByKey(e, keyTarget(e.key, from, options.length, GRID_STEPS), group, "button[role=radio]", disabled, onChange);
  };
  return (
    <div aria-label={label} className="kit-segmented kit-segmented--animated" onKeyDown={onKey} ref={group} role="radiogroup">
      {options.map((o, i) => (
        <button aria-checked={i === value} aria-disabled={disabled.includes(i) || undefined} key={o} onClick={() => !disabled.includes(i) && onChange(i)} role="radio" tabIndex={i === value ? 0 : -1} type="button">
          {o}
        </button>
      ))}
      <span aria-hidden="true" className="kit-segmented__indicator" style={style} />
    </div>
  );
}
