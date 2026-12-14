/**
 * UI kit component for React projects: renders the kit's markup (styles/kit/kit.css), needs only React.
 * Adapted from an open-source component library (MIT licence; see ../LICENSE-kokonutui.txt).
 */
import { useId, useMemo, useState } from "react";

export interface SearchOption {
  value: string;
  label: string;
  meta?: string;
}

/** The options whose label holds the text (trimmed, any case); all of them for no text. */
function matching(options: SearchOption[], text: string) {
  const q = text.trim().toLowerCase();
  return q ? options.filter((o) => o.label.toLowerCase().includes(q)) : options;
}

/** The read-out count of results. */
const resultsText = (n: number) => (n === 1 ? "1 result" : n + " results");

/** The active option after a step among count options, wrapping; -1 when there are none. */
const stepped = (active: number, by: number, count: number) => (count ? (active + by + count) % count : -1);

type KeyAct = "down" | "up" | "pick" | "close" | "clear";
const ARROWS = new Map<string, KeyAct>([["ArrowDown", "down"], ["ArrowUp", "up"]]);

/**
 * What a key does: the arrows move, Enter picks the active option, Escape closes the list or, with the
 * list already closed, clears the text; null for a key that does nothing here. The caller drops a key
 * that ends an input-method composition (isComposing) before it asks.
 */
function keyAct(key: string, canPick: boolean, expanded: boolean, hasText: boolean): KeyAct | null {
  if (key === "Escape") return expanded ? "close" : hasText ? "clear" : null;
  if (key === "Enter") return canPick ? "pick" : null;
  return ARROWS.get(key) ?? null;
}

/** The suggestion list; a mouse press picks an option and keeps focus in the box. */
function SearchList({ listId, shown, active, expanded, pick }: { listId: string; shown: SearchOption[]; active: number; expanded: boolean; pick: (o: SearchOption) => void }) {
  return (
    <ul className="kit-search__list" hidden={!expanded} id={listId} role="listbox">
      {expanded
        ? shown.map((o, i) => (
            <li
              aria-selected={i === active}
              className={`kit-search__item${i === active ? " is-active" : ""}`}
              id={listId + "-" + i}
              key={o.value}
              onMouseDown={(e) => {
                e.preventDefault();
                pick(o);
              }}
              role="option"
            >
              <span>{o.label}</span>
              {o.meta && <span className="kit-search__meta">{o.meta}</span>}
            </li>
          ))
        : null}
    </ul>
  );
}

/** A search box with a suggestion list (a combo box); arrow keys and Enter pick one, the number of suggestions is read out. */
export function SearchBox({ options, onPick, placeholder = "Search", label = "Search" }: { options: SearchOption[]; onPick: (o: SearchOption) => void; placeholder?: string; label?: string }) {
  const [text, setText] = useState("");
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(-1);
  const [said, setSaid] = useState("");
  const listId = useId();
  const shown = useMemo(() => matching(options, text), [text, options]);
  const pick = (o: SearchOption | undefined) => {
    if (!o) return;
    setText(o.label);
    setOpen(false);
    onPick(o);
  };
  const expanded = open && shown.length > 0;
  const acts: Record<KeyAct, () => void> = {
    down: () => setActive((a) => stepped(a, 1, shown.length)),
    up: () => setActive((a) => stepped(a, -1, shown.length)),
    pick: () => pick(shown[active]),
    close: () => setOpen(false),
    // A second Escape (the list already closed) clears the text.
    clear: () => {
      setText("");
      setActive(-1);
    },
  };
  const onKey = (e: React.KeyboardEvent<HTMLInputElement>) => {
    if (e.nativeEvent.isComposing) return; // Enter or Escape that ends an input-method composition
    const act = keyAct(e.key, active >= 0, expanded, text !== "");
    if (!act) return;
    e.preventDefault();
    if (e.key === "Escape") e.stopPropagation(); // the list or the text only: a dialog or side panel around it stays open
    acts[act]();
  };
  return (
    <div className="kit-search">
      <input
        aria-activedescendant={expanded && active >= 0 ? listId + "-" + active : undefined}
        aria-autocomplete="list"
        aria-controls={listId}
        aria-expanded={expanded}
        aria-label={label}
        className="kit-input"
        onBlur={() => window.setTimeout(() => setOpen(false), 120)}
        onChange={(e) => {
          setText(e.target.value);
          setOpen(true);
          setActive(-1);
          setSaid(resultsText(matching(options, e.target.value).length));
        }}
        onFocus={() => setOpen(true)}
        onKeyDown={onKey}
        placeholder={placeholder}
        role="combobox"
        value={text}
      />
      <SearchList active={active} expanded={expanded} listId={listId} pick={pick} shown={shown} />
      <span aria-live="polite" className="kit-sr-only">
        {said}
      </span>
    </div>
  );
}
